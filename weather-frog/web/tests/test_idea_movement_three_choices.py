"""Movement: three choices. Settings has one picker (Still, Gentle, Lively) in place of the speed slider and the
"Keep the scene still" switch. It writes the values the app already keeps: Still is wf-calm = true, Gentle is speed 1,
Lively is speed 2. A speed saved by an older version shows as the nearest choice and is left alone until a choice is
made. The words and numbers come from js/movement-choice.js (the iPhone app has the same in Core/MovementChoice.swift)."""
from harness import test, Session
from test_app import SCENE_NOW

LIB = "import('./js/movement-choice.js')"
SAVED = "[JSON.parse(localStorage.getItem('wf-calm')), JSON.parse(localStorage.getItem('wf-speed'))]"
CHECKED = "[...document.querySelectorAll('#movement input[name=movement]')].filter(e => e.checked).map(e => e.value)"
STILL_CLASS = "document.documentElement.classList.contains('calm')"


def open_settings(p):
    p.click("#t-places"); p.click("#openSettings")
    p.wait_for_selector("#movement", state="visible")


def said(p, text):
    p.wait_for_function("t => document.getElementById('announce').textContent === t", arg=text)


@test
def idea_movement_three_choices_rules(browser, base):
    """Which choice the saved values show as, and which values each choice saves."""
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    assert p.evaluate(LIB + ".then(m => m.MOVEMENT.map(c => [c.id, c.name, c.about]))") == [
        ["still", "Still", "The animals, rain and snow stay still."],
        ["gentle", "Gentle", "The usual speed."],
        ["lively", "Lively", "The animals move faster."]]
    # Every step of the old slider goes to the nearest choice; half way counts as Gentle.
    speeds = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.25, 2.5, 2.75, 3]
    assert p.evaluate(LIB + ".then(m => %s.map(v => m.movementChoice(false, v)))" % speeds) == ["gentle"] * 6 + ["lively"] * 6
    # "Keep still" wins over any speed; a speed that is not a number counts as the usual one.
    assert p.evaluate(LIB + ".then(m => [m.movementChoice(true, 1), m.movementChoice(true, 3), m.movementChoice(false, undefined), m.movementChoice(false, 0)])") == [
        "still", "still", "gentle", "gentle"]
    assert p.evaluate(LIB + ".then(m => [m.movementValues('still', 1.75), m.movementValues('gentle', 3), m.movementValues('lively', 0.25)])") == [
        {"calm": True, "speed": 1.75}, {"calm": False, "speed": 1}, {"calm": False, "speed": 2}]
    assert p.evaluate(LIB + ".then(m => [m.movementAnnouncement('still', false), m.movementAnnouncement('gentle', true), m.movementAnnouncement('lively', false)])") == [
        "The scene is still.", "The scene moves again. Movement: Gentle.", "Movement: Lively."]
    s.close()


@test
def idea_movement_three_choices_picker(browser, base):
    """The picker in Settings: three choices with their words, no slider, and each choice saved and remembered."""
    s = Session(browser, base, places=["pdx"])
    p = s.open()
    open_settings(p)
    assert p.get_attribute("#movement", "role") == "radiogroup" and p.inner_text("#gh-motion") == "Movement"
    rows = p.eval_on_selector_all("#movement label.row", "els => els.map(e => [e.querySelector('input').value, e.querySelector('.grow').childNodes[0].textContent, e.querySelector('small').textContent])")
    assert rows == [["still", "Still", "The animals, rain and snow stay still."], ["gentle", "Gentle", "The usual speed."], ["lively", "Lively", "The animals move faster."]], rows
    assert p.locator("#speed").count() == 0 and p.locator("#tab-settings input[type=range], #movement input[type=checkbox]").count() == 0, "the slider and the switch are gone"
    for box in p.eval_on_selector_all("#movement label.row", "els => els.map(e => e.getBoundingClientRect().height)"):
        assert box >= 44, box
    # Gentle is the choice until another is made.
    assert p.evaluate(CHECKED) == ["gentle"] and not p.evaluate(STILL_CLASS)
    p.check("#moveLively")
    assert p.evaluate(SAVED) == [False, 2] and p.evaluate(CHECKED) == ["lively"]
    said(p, "Movement: Lively.")
    # Still keeps the scene still and leaves the saved speed alone.
    p.check("#calm")
    assert p.evaluate(SAVED) == [True, 2] and p.evaluate(CHECKED) == ["still"] and p.evaluate(STILL_CLASS)
    said(p, "The scene is still.")
    p.click("#settingsBack"); p.click("#t-forecast")
    p.wait_for_timeout(200)
    a = p.evaluate(SCENE_NOW); p.wait_for_timeout(500)
    assert p.evaluate(SCENE_NOW) == a, "kept still"
    # Remembered after the page is opened again.
    p.reload(); p.wait_for_selector("#animals .critter")
    open_settings(p)
    assert p.evaluate(CHECKED) == ["still"] and p.evaluate(STILL_CLASS)
    # Gentle starts the scene again at the usual speed.
    p.check("#moveGentle")
    assert p.evaluate(SAVED) == [False, 1] and p.evaluate(CHECKED) == ["gentle"] and not p.evaluate(STILL_CLASS)
    said(p, "The scene moves again. Movement: Gentle.")
    p.click("#settingsBack"); p.click("#t-forecast")
    a = p.evaluate(SCENE_NOW); p.wait_for_timeout(500)
    assert p.evaluate(SCENE_NOW)["t"] > a["t"], "the animals move again"
    s.assert_no_console_errors()
    s.close()


@test
def idea_movement_three_choices_older_speeds(browser, base):
    """A speed saved by the old slider shows as the nearest choice and is not rewritten until a choice is made."""
    for speed, calm, want in [(0.5, False, "gentle"), (1.5, False, "gentle"), (1.75, False, "lively"), (3, False, "lively"), (2.75, True, "still")]:
        s = Session(browser, base, places=["pdx"], extra_storage={"wf-speed": speed, "wf-calm": calm})
        p = s.open()
        open_settings(p)
        assert p.evaluate(CHECKED) == [want], (speed, calm, p.evaluate(CHECKED))
        assert p.evaluate(SAVED) == [calm, speed], "only looking does not change what is saved"
        s.close()
    # From a slow saved speed, choosing Lively and then Gentle writes the two plain speeds.
    s = Session(browser, base, places=["pdx"], extra_storage={"wf-speed": 0.5})
    p = s.open()
    open_settings(p)
    p.check("#moveLively")
    assert p.evaluate(SAVED) == [False, 2]
    p.check("#moveGentle")
    assert p.evaluate(SAVED) == [False, 1]
    s.close()
