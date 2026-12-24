// Movement: three choices. One picker in Settings (Still, Gentle, Lively) in place of a speed slider and a switch.
// It writes the values the app already keeps (S.calm and S.speed), so the scene engine is unchanged:
//   Still  -> calm = true (the saved speed is left alone)
//   Gentle -> calm = false, speed 1
//   Lively -> calm = false, speed 2
// A speed saved by an older version (0.25 up to 3) shows as the nearest choice and is only rewritten when a choice
// is made. The same words and numbers are in the iPhone app (Core/MovementChoice.swift).

export const MOVEMENT = [
  { id: "still", name: "Still", about: "The animals, rain and snow stay still." },
  { id: "gentle", name: "Gentle", about: "The usual speed." },
  { id: "lively", name: "Lively", about: "The animals move faster." },
];

// The speed each moving choice writes.
export const GENTLE_SPEED = 1, LIVELY_SPEED = 2;

// Which choice the saved values show as. Half way between the two speeds counts as Gentle, the calmer one.
export function movementChoice(calm, speed) {
  if (calm === true) return "still";
  const v = typeof speed === "number" && speed > 0 ? speed : GENTLE_SPEED;
  return v > (GENTLE_SPEED + LIVELY_SPEED) / 2 ? "lively" : "gentle";
}

// The values to save for a choice. `speed` is the speed saved now: Still keeps it.
export function movementValues(choice, speed) {
  if (choice === "still") return { calm: true, speed };
  return { calm: false, speed: choice === "lively" ? LIVELY_SPEED : GENTLE_SPEED };
}

export const movementName = (choice) => (MOVEMENT.find((m) => m.id === choice) || MOVEMENT[1]).name;

// What a screen reader hears after a choice.
export function movementAnnouncement(choice, wasStill) {
  if (choice === "still") return "The scene is still.";
  return (wasStill ? "The scene moves again. " : "") + `Movement: ${movementName(choice)}.`;
}

// The radio button for each choice. "Still" keeps the id of the old switch (calm).
export const MOVEMENT_INPUT = { still: "calm", gentle: "moveGentle", lively: "moveLively" };

// Show the saved values in the picker.
export function showMovement(doc, calm, speed) {
  const now = movementChoice(calm, speed);
  for (const m of MOVEMENT) { const el = doc.getElementById(MOVEMENT_INPUT[m.id]); if (el) el.checked = m.id === now; }
  return now;
}
