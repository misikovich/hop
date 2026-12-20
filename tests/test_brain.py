import asyncio
from unittest.mock import patch

from freefall.act.ax import AXElement
from freefall.act.executor import Executor
from freefall.act.quartz import DryRunBackend
from freefall.brain import Brain, BrainConfig, timing_table
from freefall.capture.ring import FrameRing
from freefall.clock import SessionClock
from freefall.decide.fake import FakeDecider
from freefall.providers.fake import FakeProvider
from freefall.safety.gate import SafetyGate
from freefall.safety.killswitch import KillSwitch
from freefall.types import DisplayGeometry, Frame

DISPLAY = DisplayGeometry(1, 0, 0, 1512, 982, 2.0)


def make(script, decider=None, delay=0.0, **cfg):
    clock = SessionClock()
    ring = FrameRing()
    ring.push(Frame(b"\xff\xd8jpeg", 1280, 831, clock.now(), display=DISPLAY))
    backend = DryRunBackend()
    ks = KillSwitch()
    provider = FakeProvider(script=script, chunk=5, delay_s=delay)
    decider = decider or FakeDecider({"risk": 0, "step_done": 0.9})
    brain = Brain(
        provider=provider,
        decider=decider,
        ring=ring,
        executor=Executor(backend, clock, ks),
        gate=SafetyGate(decider, platform=cfg.get("platform")),  # the brain's platform, if the test names one
        clock=clock,
        killswitch=ks,
        config=BrainConfig(**{"max_turns": 3, **cfg}),
        printer=lambda msg: None,
    )
    return brain, provider, backend, decider


def test_lines_after_a_rejected_line_never_run():
    # The type is over the length limit, so it is rejected; the Return after
    # it would submit whatever the field already held (public #1503).
    long = "x" * 2001
    brain, provider, backend, _ = make([f'click 10 10\ntype "{long}"\npress return\n', 'done "ok"\n'])
    result = asyncio.run(brain.run("test"))
    assert result.status == "done"
    assert [t.command for t in result.timings] == ["click 10 10", 'done "ok"']
    assert [e.kind for e in backend.posted].count("mouse_down") == 1
    assert not [e for e in backend.posted if e.kind not in ("mouse_move", "mouse_down", "mouse_up")]
    # The next turn names the rejected line and the one skipped after it.
    told = "\n".join(str(m.content) for m in provider.calls[1]["messages"])
    assert "type text longer than 2000 chars" in told
    assert "The 1 line(s) after the rejected line did not run: 'press return'" in told
    assert "no valid command lines" not in told


def test_a_rejected_line_stops_the_rest_of_its_reply_but_not_the_run():
    # Off screen, then a type that would go into whichever field has focus,
    # then a done that would end the task on a step that never ran.
    brain, provider, backend, _ = make(['click 99999 10\ntype "hello"\ndone "ok"\n', 'done "ok"\n'])
    result = asyncio.run(brain.run("test"))
    assert result.status == "done" and len(provider.calls) == 2
    assert [t.command for t in result.timings] == ['done "ok"']
    assert not backend.posted
    told = "\n".join(str(m.content) for m in provider.calls[1]["messages"])
    assert "The 2 line(s) after the rejected line did not run: 'type \"hello\"'; 'done \"ok\"'" in told


def test_target_decider_sees_the_newest_frame():
    brain, _, _, decider = make('done "ok"\n', verify_done=False)
    brain.cursor = lambda: (50, 30)
    brain.ax_chain = lambda x, y: [AXElement("AXButton", "Save"), AXElement("AXWindow", "Editor")]
    brain.transcript.append("What does this do?")
    newest = brain.ring.push(Frame(b"new screen", 1280, 831, brain.clock.now(), display=DISPLAY))

    with patch.object(decider, "decide", wraps=decider.decide) as decide:
        asyncio.run(brain.run("Explain the control"))

    decide.assert_awaited_once()
    assert decider.calls[0]["questions"] == ["target"]
    assert decide.await_args.kwargs["images"] == [newest]


def test_commands_dispatch_while_model_is_still_streaming():
    script = "click 10 10\n" + "x" * 200 + '\ndone "ok"\n'
    brain, provider, backend, _ = make(script, delay=0.005)
    result = asyncio.run(brain.run("test"))
    assert result.status == "done"
    first = result.timings[0]
    # The click was dispatched long before the provider finished streaming.
    assert first.dispatched_t is not None
    assert provider.timing.done_at is not None
    assert brain.clock.from_mono(provider.timing.done_at) - first.dispatched_t > 0.1
    assert [e.kind for e in backend.posted][:3] == ["mouse_move", "mouse_down", "mouse_up"]


def test_lines_after_done_never_run():
    brain, provider, backend, _ = make('click 10 10\ndone "ok"\nclick 20 20\ntype "late"\n')
    result = asyncio.run(brain.run("test"))
    assert result.status == "done" and result.commands == 2
    assert [t.command for t in result.timings] == ["click 10 10", 'done "ok"']
    assert [e.kind for e in backend.posted].count("mouse_down") == 1
    assert not any(e.kind == "unicode" for e in backend.posted)


def test_cancelled_run_releases_held_input():
    brain, provider, backend, _ = make("hold shift\n" + "x" * 2000 + "\n", delay=0.01)

    async def go():
        task = asyncio.create_task(brain.run("t"))
        for _ in range(200):
            await asyncio.sleep(0.01)
            if brain.executor.held.keys:
                break
        assert brain.executor.held.keys == ["shift"]
        task.cancel()
        await asyncio.gather(task, return_exceptions=True)

    asyncio.run(go())
    assert brain.executor.held.keys == []
    assert [(e.kind, e.key) for e in backend.posted][-1] == ("key_up", "shift")


def test_context_carries_held_modifiers_and_confirmed_commands():
    scripts = ["hold shift\nclick 5 5\n", 'release shift\ndone "ok"\n']
    brain, provider, backend, _ = make(scripts)
    result = asyncio.run(brain.run("select things"))
    assert result.status == "done" and result.turns == 2
    second_ctx = provider.calls[1]["messages"][1].content
    assert "Held modifiers: shift" in second_ctx
    # Held keys no longer need a confirmation: only sends, deletes, payments, credentials do.
    assert "click 5 5 (ok, simulated" in second_ctx and "would ask user" not in second_ctx
    assert "Mode: dry-run" in second_ctx
    assert brain.executor.held.describe() == "none"


def test_rejected_lines_feed_back_and_risky_commands_are_flagged():
    scripts = ["click 99999 1\n", 'type "pay now"\ndone "x"\n']
    decider = FakeDecider({"risk": 4})
    brain, provider, backend, _ = make(scripts, decider=decider)
    brain.gate.local_risk = False  # this case checks the decider's score, not the floor route
    result = asyncio.run(brain.run("t"))
    ctx2 = provider.calls[1]["messages"][1].content
    assert "rejected 'click 99999 1'" in ctx2
    typed = [t for t in result.timings if t.command.startswith("type")][0]
    assert typed.extra["verdict"] == "confirm" and typed.extra["risk"] == 1.0
    assert "risk" in decider.calls[0]["questions"]


def test_live_mode_denies_unconfirmed_risky_action():
    brain, provider, backend, _ = make(['type "delete everything"\ndone "x"\n'], decider=FakeDecider({"risk": 4}))
    brain.cfg.dry_run = False
    brain.gate.live = True  # no confirm callback -> deny
    result = asyncio.run(brain.run("t"))
    assert backend.posted == []
    assert result.timings[0].extra["verdict"] == "deny"


def test_kill_switch_stops_run():
    brain, provider, backend, _ = make(["click 1 1\n" * 50], delay=0.01)

    async def go():
        async def kill():
            # Fire once the first click has landed, not after a wall-clock delay. On
            # Windows the event loop's clock ticks about every 15 ms and it runs any
            # timer due within one tick straight away, so the provider's 10 ms sleeps
            # never wait and the whole script streams out well before 0.05 s.
            while not backend.posted:
                await asyncio.sleep(0)
            brain.killswitch.trigger("test")

        asyncio.create_task(kill())
        return await brain.run("t")

    result = asyncio.run(go())
    assert result.status == "stopped"
    assert len(result.timings) < 50


def test_step_done_verification_and_timing_table():
    brain, provider, backend, decider = make(['done "finished"\n'])
    result = asyncio.run(brain.run("t"))
    assert result.summary == "finished"
    assert any("step_done" in c["questions"] for c in decider.calls)
    table = timing_table(result.timings)
    assert "obs" in table and "done" in table


def test_step_done_context_names_recent_actions():
    brain, provider, backend, decider = make(['scroll 10 10 0 1\ndone "finished"\n'])
    result = asyncio.run(brain.run("scroll the page"))
    assert result.status == "done"
    step = next(c for c in decider.calls if "step_done" in c["questions"])
    assert "Recent actions: scroll" in step["text"]
    assert "done" in step["text"]


def test_no_commands_produces_feedback():
    brain, provider, backend, _ = make(["I think I should click.\n", 'done "ok"\n'])
    asyncio.run(brain.run("t"))
    assert "no valid command lines" in provider.calls[1]["messages"][1].content


def test_note_and_task_commands_update_store():
    brain, provider, backend, _ = make(['note "the button is blue"\ntask add "second job"\ndone "ok"\n'])
    asyncio.run(brain.run("first job"))
    titles = [t.title for t in brain.tasks.list()]
    assert titles == ["first job", "second job"]
    assert brain.tasks.notes() == ["the button is blue"]


def test_done_with_low_step_done_is_unverified_in_dry_run():
    brain, provider, backend, _ = make(['done "searched"\n'], decider=FakeDecider({"risk": 0, "step_done": 0.0}))
    result = asyncio.run(brain.run("t"))
    assert result.status == "unverified" and result.verified_p == 0.0
    assert "step_done p=0.00" in result.error and "dry-run" in result.error
    assert len(provider.calls) == 1


def clicks(backend):
    return [e for e in backend.posted if e.kind == "mouse_down"]


def test_early_step_done_ends_task_before_the_next_turn_acts():
    # The model would click again; step_done already sees the task complete.
    scripts = ["click 10 10\n", 'click 20 20\ndone "x"\n']
    decider = FakeDecider({"risk": 0, "step_done": 0.9}, delay_s=0.05)
    brain, provider, backend, _ = make(scripts, decider=decider, app_response_timeout_s=0.05)
    brain.cfg.dry_run = False
    result = asyncio.run(brain.run("t"))
    assert result.status == "done" and result.verified_p == 0.9 and result.turns == 1
    assert "step_done" in result.summary
    # The second turn streamed (overlapped) but its click was held, then dropped.
    assert len(provider.calls) == 2
    assert len(clicks(backend)) == 1
    assert [t.command for t in result.timings] == ["click 10 10"]


def test_early_step_done_below_threshold_lets_the_turn_act():
    scripts = ["click 10 10\n", 'click 20 20\ndone "x"\n']
    decider = FakeDecider({"risk": 0, "step_done": 0.6}, delay_s=0.05)
    brain, provider, backend, _ = make(scripts, decider=decider, app_response_timeout_s=0.05)
    brain.cfg.dry_run = False
    _screen_moves_after_each_action(brain)  # a click that changes nothing is not done (public #624)
    result = asyncio.run(brain.run("t"))
    assert result.status == "done" and result.turns == 2 and result.summary == "x"
    assert len(clicks(backend)) == 2


def test_early_step_done_is_off_in_dry_run_and_when_disabled():
    scripts = ["click 10 10\n", 'done "x"\n']
    for dry, thr in ((True, 0.8), (False, None)):
        brain, provider, backend, decider = make(scripts, app_response_timeout_s=0.05, early_done_threshold=thr)
        brain.cfg.dry_run = dry
        result = asyncio.run(brain.run("t"))
        assert result.turns == 2 and result.summary == "x"


def test_small_changes_never_trigger_needs_replan():
    brain, *_ = make(['done "x"\n'])
    f = Frame(b"", 1000, 500, 0.0)
    f.meta["changed_rect"] = []
    assert brain._small_change(f)
    f.meta["changed_rect"] = [0, 0, 50, 50]
    assert brain._small_change(f)
    f.meta["changed_rect"] = [0, 0, 400, 300]
    assert not brain._small_change(f)
    del f.meta["changed_rect"]
    assert not brain._small_change(f)


def test_a_new_window_is_never_a_small_change():
    brain, *_ = make(['done "x"\n'])
    base = Frame(b"", 1000, 500, 0.0)
    base.meta["windows"] = 1
    f = Frame(b"", 1000, 500, 1.0)
    f.meta.update(changed_rect=[10, 10, 40, 20], windows=1)
    assert brain._small_change(f, base)
    f.meta["windows"] = 2  # a small dialog opened
    assert not brain._small_change(f, base)
    g = Frame(b"", 1000, 560, 1.0)  # the captured area grew
    g.meta.update(changed_rect=[10, 10, 40, 20], windows=1)
    assert not brain._small_change(g, base)


def test_done_with_low_step_done_keeps_going_in_live_mode():
    scripts = ['done "too early"\n', 'done "really done"\n']
    brain, provider, backend, _ = make(scripts, decider=FakeDecider({"risk": 0, "step_done": 0.1}), max_turns=2)
    brain.cfg.dry_run = False
    result = asyncio.run(brain.run("t"))
    assert len(provider.calls) == 2
    assert "not done yet" in provider.calls[1]["messages"][1].content
    assert result.status == "unverified" and "no turns left" in result.error


def test_step_done_timeout_does_not_report_success_or_repeat_an_action():
    class TimeoutDecider(FakeDecider):
        async def decide(self, questions, **kwargs):
            if questions[0].name == "step_done":
                raise TimeoutError("offline test")
            return await super().decide(questions, **kwargs)

    brain, provider, backend, _ = make(
        'click 10 10\ndone "selected"\n',
        decider=TimeoutDecider({"risk": 0}),
        dry_run=False,
        app_response_timeout_s=0.01,
    )
    _screen_moves_after_each_action(brain)  # the click selected the row
    result = asyncio.run(brain.run("select the row"))
    assert result.status == "unverified" and result.verified_p is None
    assert result.summary == "selected" and "step_done" in result.error
    assert len(provider.calls) == 1 and len(clicks(backend)) == 1


def test_missing_step_done_probability_is_unverified():
    from freefall.decide.base import Answer

    class NoProbability(FakeDecider):
        async def decide(self, questions, **kwargs):
            return [Answer("step_done", "predicate")]

    brain, *_ = make('done "ready"\n', decider=NoProbability(), dry_run=False)
    result = asyncio.run(brain.run("check the label"))
    assert result.status == "unverified" and result.verified_p is None


def test_missing_verifier_preserves_dry_run_and_explicit_opt_out():
    for options in ({"dry_run": True}, {"dry_run": False, "verify_done": False}):
        brain, *_ = make('done "ready"\n', **options)
        brain.decider = None
        result = asyncio.run(brain.run("check the label"))
        assert result.status == "done" and result.verified_p is None


def test_a_question_to_the_user_ends_the_run_instead_of_asking_again():
    """#94: the prompt says "If you need the user, use say". A turn that only
    asks must hand over to the user, not start another turn on the same
    screen and ask the same question again until max_turns."""
    question = 'say "Should I search YouTube or Google?"\n'
    brain, provider, backend, _ = make(question, max_turns=6, dry_run=False, app_response_timeout_s=0.01)
    result = asyncio.run(brain.run("search for news"))
    assert result.status == "asked" and result.turns == 1
    assert result.summary == "Should I search YouTube or Google?"
    assert len(provider.calls) == 1


def test_saying_while_acting_or_waiting_is_not_a_question():
    # Narration with an action, or with a wait for the page, keeps the run going.
    for turn in ('say "Opening Chrome"\npress cmd+space\n', 'say "Waiting for the page"\nwait 100\n'):
        brain, provider, _, _ = make(
            [turn, 'done "ok"\n'], dry_run=False, app_response_timeout_s=0.01, early_done_threshold=None
        )
        result = asyncio.run(brain.run("open chrome"))
        assert result.status == "done" and result.turns == 2, turn


def test_saying_while_drawing_is_not_a_question():
    # A say with a drawing shows the user something; the run keeps going.
    brain, provider, _, _ = make(
        ['circle 40 18 12\nsay "This is the button"\n', 'done "ok"\n'],
        dry_run=False,
        app_response_timeout_s=0.01,
        early_done_threshold=None,
    )
    result = asyncio.run(brain.run("show me the button"))
    assert result.status == "done" and result.turns == 2


def test_drawing_on_and_on_ends_after_two_draw_only_turns():
    """A "draw something" request drew 24 overlay shapes over six turns and
    never wrote done. One draw-only turn gets a nudge, a second ends the run."""
    from freefall.brain.loop import DREW_ONLY_FEEDBACK

    turn = 'circle 40 18 12\narrow 10 10 30 30 "here"\nlabel 50 50 "hi"\n'
    brain, provider, _, _ = make(turn, max_turns=6, dry_run=False, app_response_timeout_s=0.01)
    result = asyncio.run(brain.run("draw something on the screen"))
    assert result.status == "done" and result.turns == 2
    assert len(provider.calls) == 2
    assert DREW_ONLY_FEEDBACK in provider.calls[1]["messages"][-1].content


def test_done_with_a_drawing_needs_no_screen_change():
    # Drawings change nothing in the app: the verifier has nothing to check.
    brain, provider, _, _ = make(
        'circle 40 18 12\ndone "drew a circle"\n',
        decider=FakeDecider({"risk": 0, "step_done": 0.1}),
        max_turns=6,
        dry_run=False,
        app_response_timeout_s=0.01,
    )
    result = asyncio.run(brain.run("draw a circle"))
    assert result.status == "done" and result.turns == 1 and result.summary == "drew a circle"


def test_marking_a_target_then_acting_next_turn_still_acts():
    brain, provider, backend, _ = make(
        ['box 10 10 20 20 "Send"\n', "click 15 15\n", 'done "sent"\n'],
        max_turns=6,
        dry_run=False,
        app_response_timeout_s=0.01,
        early_done_threshold=None,
    )
    result = asyncio.run(brain.run("press send"))
    assert len(clicks(backend)) == 1
    assert result.status == "done" and result.turns == 3


def test_a_question_after_some_work_still_hands_over():
    scripts = ["click 10 10\n", 'note "two results"\nsay "Which of the two results do you want?"\n']
    brain, provider, _, _ = make(
        scripts,
        decider=FakeDecider({"risk": 0, "step_done": 0.1}),
        max_turns=6,
        dry_run=False,
        app_response_timeout_s=0.01,
    )
    result = asyncio.run(brain.run("open the result"))
    assert result.status == "asked" and result.turns == 2 and len(provider.calls) == 2


def _live(script, decider=None, **cfg):
    return make(
        script,
        decider=decider or FakeDecider({"risk": 0, "step_done": 0.1}),
        dry_run=False,
        app_response_timeout_s=0.01,
        **{"max_turns": 6, **cfg},
    )


def _clicks(backend):
    return sum(e.kind == "mouse_down" for e in backend.posted)


def test_the_same_actions_three_turns_running_stop_the_run():
    """#95: a click that does nothing used to be posted every turn until max_turns."""
    brain, provider, backend, _ = _live("click 746 519\n")
    result = asyncio.run(brain.run("open the video"))
    assert result.status == "stuck" and result.turns == 3
    assert len(provider.calls) == 3 and _clicks(backend) == 2  # the third copy never ran
    assert "click 746 519" in result.error
    # The model was told before its third turn.
    assert "exactly the same actions as last turn: click 746 519" in provider.calls[2]["messages"][1].content


def test_doing_something_different_after_the_warning_continues():
    scripts = ["click 746 519\n", "click 746 519\n", "click 100 200\n", 'done "opened"\n']
    brain, provider, backend, _ = _live(
        scripts, decider=FakeDecider({"risk": 0, "step_done": 0.9}), early_done_threshold=None
    )
    result = asyncio.run(brain.run("open the video"))
    assert result.status == "done" and result.turns == 4 and _clicks(backend) == 3


def test_a_repeated_line_is_skipped_but_the_rest_of_the_turn_runs():
    scripts = ["click 746 519\n", "click 746 519\n", 'click 746 519\ntype "cats"\n', 'done "searched"\n']
    brain, provider, backend, _ = _live(
        scripts, decider=FakeDecider({"risk": 0, "step_done": 0.9}), early_done_threshold=None
    )
    result = asyncio.run(brain.run("search cats"))
    assert result.status == "done" and _clicks(backend) == 2
    assert any(e.kind == "unicode" for e in backend.posted)
    assert "click 746 519 (skipped: the same action already ran" in provider.calls[3]["messages"][1].content


def _screen_moves_after_each_action(brain):
    run = brain.executor.execute

    async def execute(cmd, frame):
        res = await run(cmd, frame)
        # The screen moved: a new, changed frame arrives after each action. It
        # reuses the last frame's time, as a coarse clock (Windows) can: the
        # guard must not depend on timestamps to see the change.
        brain.ring.push(
            Frame(b"\xff\xd8moved" + bytes([brain.ring.seq]), 1280, 831, brain.ring.newest().t, display=DISPLAY)
        )
        return res

    brain.executor.execute = execute


def test_scrolling_that_moves_the_screen_is_not_stuck():
    brain, provider, backend, _ = _live("scroll 640 400 0 500\n", max_turns=5)
    _screen_moves_after_each_action(brain)
    result = asyncio.run(brain.run("find the pricing table"))
    assert result.status == "max_turns" and result.turns == 5


def test_the_same_click_that_keeps_changing_the_screen_is_not_stuck():
    """A wizard's Next button sits in the same place on every page: clicking it
    again is progress as long as each click changes the screen."""
    brain, provider, backend, _ = _live("click 900 700\n", max_turns=5)
    _screen_moves_after_each_action(brain)
    result = asyncio.run(brain.run("finish the setup wizard"))
    assert result.status == "max_turns" and result.turns == 5 and _clicks(backend) == 5
    assert not any("exactly the same actions" in c["messages"][1].content for c in provider.calls)


def test_the_same_click_stops_once_the_screen_stops_changing():
    """The wizard's last page: Next no longer changes anything, so the
    following repeats count and the run ends as stuck."""
    brain, provider, backend, _ = _live("click 900 700\n", max_turns=8)
    run = brain.executor.execute
    pages = iter(range(2))  # the first two clicks turn a page, later ones do nothing

    async def execute(cmd, frame):
        res = await run(cmd, frame)
        if next(pages, None) is not None:
            brain.ring.push(
                Frame(b"\xff\xd8page" + bytes([brain.ring.seq]), 1280, 831, brain.ring.newest().t, display=DISPLAY)
            )
        return res

    brain.executor.execute = execute
    result = asyncio.run(brain.run("finish the setup wizard"))
    # Clicks 1-2 turn pages, click 3 changes nothing (warned), the 4th copy is skipped.
    assert result.status == "stuck" and result.turns == 4 and _clicks(backend) == 3
    assert "exactly the same actions as last turn: click 900 700" in provider.calls[3]["messages"][1].content
    assert not any("exactly the same actions" in c["messages"][1].content for c in provider.calls[:3])


def test_scrolling_that_changes_nothing_is_stuck():
    brain, provider, backend, _ = _live("scroll 640 400 0 500\n")
    result = asyncio.run(brain.run("find the pricing table"))
    assert result.status == "stuck" and result.turns == 3


def test_press_return_with_no_screen_change_gives_actionable_feedback():
    brain, provider, _, _ = make(
        ["press return\n", 'done "clicked submit"\n'],
        dry_run=False,
        app_response_timeout_s=0.01,
        early_done_threshold=None,
    )
    brain.gate.confirmations = False
    result = asyncio.run(brain.run("submit the search form"))
    assert result.status == "done" and len(provider.calls) == 2
    assert "No visible screen change after press return" in provider.calls[1]["messages"][1].content
    assert "Submit button" in provider.calls[1]["messages"][1].content


def test_no_change_feedback_sends_no_extra_frames():
    """Public #624: the no-change note is text only; each turn still sends the
    model one screenshot, as on a turn whose action changed the screen."""
    brain, provider, _, decider = _live(
        ["click 746 519\n", "click 100 200\n", 'done "opened"\n'],
        decider=FakeDecider({"risk": 0, "step_done": 0.9}),
        early_done_threshold=None,
    )
    seq0 = brain.ring.newest().seq
    result = asyncio.run(brain.run("open the video"))
    assert result.status == "done" and len(provider.calls) == 3
    assert "No visible screen change after click 746 519" in provider.calls[1]["messages"][1].content
    assert "No visible screen change after click 100 200" in provider.calls[2]["messages"][1].content
    assert [c["images"] for c in provider.calls] == [1, 1, 1]
    assert brain.ring.newest().seq == seq0  # nothing captured or synthesized beyond the one frame


def test_an_action_that_changes_nothing_does_not_finish_the_run():
    """Public #624: `click; done` in one turn where the click changed nothing
    is not done. The model is told and gets another turn; a done with no
    action after it (the task was already complete) is accepted."""
    brain, provider, backend, _ = _live(
        ['click 746 519\ndone "submitted"\n', 'done "already submitted"\n'],
        decider=FakeDecider({"risk": 0, "step_done": 0.9}),
        early_done_threshold=None,
    )
    result = asyncio.run(brain.run("submit the form"))
    assert len(provider.calls) == 2, result
    assert "No visible screen change after click 746 519" in provider.calls[1]["messages"][1].content
    assert result.status == "done" and result.summary == "already submitted"


def test_an_action_that_changes_nothing_does_not_finish_an_unverified_run():
    brain, provider, _, _ = _live(
        ['click 746 519\ndone "submitted"\n', "click 100 200\n"],
        early_done_threshold=None,
        verify_done=False,
        max_turns=2,
    )
    result = asyncio.run(brain.run("submit the form"))
    assert result.status != "done", result
    assert len(provider.calls) == 2


def test_a_change_stamped_with_the_dispatch_time_still_counts_as_a_change():
    """A coarse clock (Windows) can give the frame that shows the click's effect
    the same time as the click: that is a change, not a no-op."""
    brain, provider, _, _ = _live(
        ['click 746 519\ndone "submitted"\n'], decider=FakeDecider({"risk": 0, "step_done": 0.9})
    )
    _screen_moves_after_each_action(brain)
    result = asyncio.run(brain.run("submit the form"))
    assert result.status == "done" and result.turns == 1 and len(provider.calls) == 1


def test_background_double_clicks_wait_for_new_evidence():
    brain, provider, backend, _ = _live(
        ["double 90 90\ndouble 200 200\n", "double 300 300\n", 'say "Please reveal the file?"\n'],
        background=True,
        app_client=True,
        early_done_threshold=None,
    )
    asyncio.run(brain.run("open a desktop picture"))
    assert _clicks(backend) == 2  # one double click
    assert "Do not double-click more guessed coordinates" in provider.calls[1]["messages"][1].content
    assert "Double-click skipped" in provider.calls[2]["messages"][1].content


def test_background_url_opens_once_even_as_frames_change():
    pair = 'open "Safari"\nopen "https://example.com"\n'
    brain, provider, _, _ = _live(
        [pair, pair, pair, pair, pair + "wait 3000\n", 'done "opened"\n'],
        background=True,
        app_client=True,
        early_done_threshold=None,
        verify_done=False,
    )
    _screen_moves_after_each_action(brain)
    with patch.object(brain.executor, "execute", wraps=brain.executor.execute) as execute:
        result = asyncio.run(brain.run("open example.com in Safari"))
    urls = [call.args[0].args["text"] for call in execute.call_args_list if call.args[0].verb == "open"]
    assert urls.count("https://example.com") == 1
    assert "browser accepted the link" in provider.calls[1]["messages"][1].content
    assert result.status == "done"


def test_background_duplicate_in_one_reply_skips_dependent_input_but_allows_other_links():
    brain, _, backend, _ = _live(
        [
            'open "https://example.com"\nopen "https://EXAMPLE.com:443/"\ntype "wrong field"\n',
            'open "https://example.com/watch?v=2"\ndone "ok"\n',
        ],
        background=True,
        early_done_threshold=None,
        verify_done=False,
    )
    with patch.object(brain.executor, "execute", wraps=brain.executor.execute) as execute:
        asyncio.run(brain.run("open two different links"))
    assert [c.args[0].verb for c in execute.call_args_list] == ["open", "open", "done"]
    assert not backend.posted


def test_background_context_click_does_not_loop_through_wait_and_inspect():
    brain, provider, backend, _ = _live(
        [
            "click 75 169 right\nwait 1\n",
            "rightclick 75 169\nwait 1\ninspect 0 125 250 375\n",
            'say "Which tabs should I close?"\n',
        ],
        background=True,
        early_done_threshold=None,
    )
    _screen_moves_after_each_action(brain)
    result = asyncio.run(brain.run("You opened too many tabs"))
    assert _clicks(backend) == 1
    assert "Already right-clicked" in provider.calls[2]["messages"][1].content
    assert result.status == "asked"


def test_background_failed_url_open_is_not_remembered_as_success():
    from freefall.act.executor import ExecResult

    brain, _, _, _ = _live('open "https://example.com/"\n', background=True)

    async def fail(cmd, frame):
        return ExecResult(cmd, error="open_failed")

    brain.executor.execute = fail
    result = asyncio.run(brain.run("open example.com"))
    assert result.status == "stopped"
    assert not brain._opened_links


def test_background_open_with_done_skips_settle_and_verifies():
    brain, provider, _, _ = make(
        'open "Safari"\ndone "opened Safari"\n',
        dry_run=False,
        max_turns=6,
        background=True,
        app_client=True,
        decider=FakeDecider({"risk": 0, "step_done": 0.0}),
        app_response_timeout_s=1.5,
        early_done_threshold=None,
    )
    import time

    t0 = time.monotonic()
    result = asyncio.run(brain.run("open Safari"))
    elapsed = time.monotonic() - t0
    assert result.status == "done" and result.summary == "opened Safari"
    assert result.turns == 1 and elapsed < 0.8


def test_background_duplicate_allows_done_without_blocking_verdict():
    brain, _, backend, _ = _live(
        [
            'open "https://example.com"\n',
            'open "https://www.EXAMPLE.com:443/"\ntype "ignored"\ndone "already open"\n',
        ],
        background=True,
        early_done_threshold=None,
        verify_done=False,
    )
    with patch.object(brain.executor, "execute", wraps=brain.executor.execute) as execute:
        result = asyncio.run(brain.run("open example.com"))
    assert result.status == "done" and result.summary == "already open"
    assert [c.args[0].verb for c in execute.call_args_list] == ["open", "done"]
    assert not backend.posted
    dup_timing = [t for t in result.timings if t.extra.get("repeat_skipped")][0]
    assert dup_timing.extra["verdict"] == "skip"


def test_background_url_duplicate_is_keyed_by_browser():
    brain, _, _, _ = _live(
        [
            'open "Safari"\nopen "https://example.com"\n',
            'open "Chrome"\nopen "https://example.com"\n',
            'open "Safari"\nopen "https://www.example.com/"\ndone "ok"\n',
        ],
        background=True,
        early_done_threshold=None,
        verify_done=False,
    )
    with patch.object(brain.executor, "execute", wraps=brain.executor.execute) as execute:
        result = asyncio.run(brain.run("open example.com in Safari and Chrome"))
    assert result.status == "done"
    urls = [
        c.args[0].args["text"]
        for c in execute.call_args_list
        if c.args[0].verb == "open" and "http" in c.args[0].args["text"]
    ]
    assert urls == ["https://example.com", "https://example.com"]


def test_same_app_accepts_finder_only_for_folder_or_unspecified():
    from freefall.brain.loop import same_app

    assert same_app("Downloads", "Finder", opened_kind="folder")
    assert same_app("Downloads", "Finder")
    assert not same_app("Safari", "Finder", opened_kind="app")
    assert not same_app("https://example.com", "Finder", opened_kind="url")


def test_background_refusal_message_names_target_app_not_front_app(monkeypatch):
    from brain_host import as_brain_host

    as_brain_host(monkeypatch, "macos")
    brain, provider, _, _ = make(
        ['press cmd+space\ndone "x"\n', 'done "ok"\n'],
        background=True,
        platform="macos",
        app_client=True,
        app_response_timeout_s=0.05,
        early_done_threshold=None,
    )
    brain.cfg.dry_run = False
    asyncio.run(brain.run("open Safari"))
    ctx2 = provider.calls[1]["messages"][1].content
    assert "keys go only to the target app" in ctx2
    assert "keys reach only the app in front" not in ctx2


def test_stale_tolerates_small_jpeg_diff_and_catches_real_change():
    from io import BytesIO
    from PIL import Image
    from freefall.commands import parse_line
    from freefall.server.dispatch import stale

    def mk_frame(rgb, t):
        buf = BytesIO()
        Image.new("RGB", (64, 64), rgb).save(buf, "JPEG", quality=95)
        return Frame(buf.getvalue(), 64, 64, t, seq=1 if t == 0 else 2, meta={"display": 1})

    cmd = parse_line("click 32 32", width=64, height=64)
    f1 = mk_frame((100, 100, 100), 0.0)
    f2_small = mk_frame((102, 102, 102), 2.0)
    f3_big = mk_frame((200, 100, 100), 2.0)
    assert not stale(cmd, f1, f2_small, 2.0)
    assert stale(cmd, f1, f3_big, 2.0)


def test_client_focus_respects_report_lag_even_on_matching_serial():
    from freefall.config import Config
    from freefall.server.dispatch import FOCUS_REPORT_LAG_S
    from freefall.server.session import Session

    s = Session(Config(provider="fake:demo", decider="fake"))
    try:
        b = s.brain()
        s.serial = 3
        s.focus_moved_serial = 3
        s.focus_moved_t = 10.0
        s.state_t = 10.0 + FOCUS_REPORT_LAG_S - 0.1
        s.state["ax_focus"] = {"role": "AXTextField", "title": "Search", "after_cmd": "c_000000000003"}
        # Event-driven focus moves may not have committed inside Electron/Chromium yet.
        assert b.client_focus() is None
        s.state_t = 10.0 + FOCUS_REPORT_LAG_S + 0.01
        assert b.client_focus() == {"role": "AXTextField", "title": "Search"}
    finally:
        s.tasks.close()


def test_session_brain_raw_handles_empty_timings_on_interrupt():
    from freefall.config import Config
    from freefall.server.session import Session

    s = Session(Config(provider="fake:demo", decider="fake"))
    try:
        s.ring.push(Frame(b"\xff\xd8jpeg", 64, 64, 0.0, seq=1, meta={"display": 1}))
        b = s.brain()
        b.interrupted.set()
        assert asyncio.run(b.raw(["press a"])) == []
    finally:
        s.tasks.close()


def test_routine_replay_rejects_mismatched_element_table():
    from freefall.elements import ElementStore
    from freefall.server.routines import replay
    from freefall.tasks.routines import Routine, Step

    async def go():
        from freefall.config import Config
        from freefall.server.session import Session

        s = Session(Config(provider="fake:demo", decider="fake"))
        try:
            s.local = False
            s.target_app = "FixtureApp"
            s.mode = "dry-run"
            s.ring.push(Frame(b"\xff\xd8jpeg", 128, 96, 0.0, seq=5, meta={"display": 1}))
            s.elements = ElementStore()
            s.elements.receive(
                {
                    "table": "t1",
                    "frame_seq": 6,  # mismatched vs frame.seq=5 (e.g. post-restart stale seq)
                    "frame": [128, 96],
                    "elements": [{"n": 1, "role": "AXButton", "title": "Go", "x": 10, "y": 10, "w": 20, "h": 10}],
                }
            )

            async def fake_request(*args, **kwargs):
                return {"ok": True, "at": 1.0, "observed": {"via": "ax-press"}}

            s.request = fake_request
            b = s.brain()
            b.elements = s.elements
            routine = Routine("go", "FixtureApp", (Step("press", "AXButton", "Go"),))
            res = await replay(b, routine)
            assert res is None
        finally:
            s.tasks.close()

    asyncio.run(go())


def test_errored_mutation_does_not_mark_turn_mutated_for_speculation():
    from freefall.act.executor import ExecResult

    brain, _, _, _ = _live(["click 10 10\n", 'done "ok"\n'], speculate=True, verify_done=False)
    brain.provider.supports_speculation = True

    async def fail_exec(cmd, frame):
        return ExecResult(cmd, error="stale_target") if cmd.verb == "click" else ExecResult(cmd)

    brain.executor.execute = fail_exec
    events = []
    brain._log = lambda t, **f: events.append((t, f))
    asyncio.run(brain.run("click once"))
    assert not any(t == "prefetch_start" for t, _ in events)


def test_router_confidence_uses_chosen_option_probability():
    from freefall import instant_router, routine_router
    from freefall.decide.base import Answer

    ans = Answer(
        "q", "choice", choice="scroll_down", confidence=None, probabilities={"planner": 0.9, "scroll_down": 0.1}
    )
    assert instant_router._confidence(ans) == 0.1
    assert routine_router._confidence(ans) == 0.1

    class CapturingDecider:
        def __init__(self):
            self.options = None

        async def decide(self, questions, *, text="", images=(), state=None):
            self.options = list(questions[0].options)
            return [Answer(questions[0].name, "choice", choice="planner", confidence=1.0)]

    dec = CapturingDecider()
    asyncio.run(instant_router.route(dec, "scroll a little", app="Notes", pointer_known=False))
    assert "back" not in dec.options and "find_on_page" not in dec.options
    assert "click" not in dec.options and "right_click" not in dec.options
    assert "scroll_down" in dec.options and "undo" in dec.options
