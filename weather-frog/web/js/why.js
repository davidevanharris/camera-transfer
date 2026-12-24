// "Why?" explainers: one short, calm answer built from the numbers on the screen right now.
// The same rules and the same words as the iPhone app (Core/WhyExplainer.swift).
// When the numbers do not fit a story there is no answer, and the "Why?" button stays away.
import { $, num, deg, U, toF, toMph } from "./util.js";
import { condKind, isFreezing, upcoming, nowOf } from "./brain.js";

// The one function: { id, question, answer } for the weather right now, or null.
// Tried in this order: fog, snow, feels colder, hot and sticky, windy, clear night.
export function why(w, now) {
  if (!w || !w.current) return null;
  // With an official alert, or freezing rain, the line beside the button is about that and not about these stories.
  if ((w.alerts && w.alerts.length) || isFreezing(w.current.code)) return null;
  const c = w.current, u = U(w.units), kind = condKind(c.code);
  if (num(c.temp) == null) return null;
  if (now == null) now = nowOf(w);
  // The sentences show whole numbers, so the rules use the same whole numbers.
  const T = Math.round(c.temp), F = Math.round(num(c.feels) ?? c.temp), tF = toF(c.temp, w.units);
  const hours = upcoming(w, 16, now), freezing = u.metric ? 0 : 32;
  const wind = num(c.wind), windMph = wind == null ? 0 : toMph(wind, w.units);
  const gusts = num(c.gusts), gustMph = gusts == null ? 0 : toMph(gusts, w.units);

  // Fog: the air has cooled to (or nearly to) its dew point.
  if (kind === "fog" && hours[0] && num(hours[0].dew) != null) {
    const D = Math.min(T, Math.round(hours[0].dew)), gap = T - D;
    if (gap === 0) return { id: "fog", question: "Why is it foggy?",
      answer: `The air has cooled to ${deg(T)}. That is cool enough for the water hiding in it to turn into tiny drops, and those drops often float low as fog.` };
    if (gap <= (u.metric ? 2 : 4)) return { id: "fog", question: "Why is it foggy?",
      answer: `The air is ${deg(T)}. At about ${deg(D)} the water hiding in it turns into tiny drops. When those two numbers are this close, the drops often float low as fog.` };
  }

  // Snow instead of rain: at or below freezing, or only just above it.
  if (kind === "snow") {
    if (T <= freezing) return { id: "snow", question: "Why is it snowing and not raining?",
      answer: `It is ${deg(T)}, and water freezes at ${deg(freezing)}. In air this cold, the water in the clouds usually falls as snowflakes instead of raindrops.` };
    if (T <= freezing + (u.metric ? 2 : 4)) return { id: "snow", question: "Why is it snowing and not raining?",
      answer: `It is ${deg(T)} down here, just above freezing at ${deg(freezing)}. High up in the clouds it is usually colder, so snowflakes often reach the ground before they melt.` };
  }

  // Feels colder: cool air, a real gap between the two temperatures, and some wind to explain it.
  if (tF <= 50 && T - F >= (u.metric ? 2 : 4) && windMph >= 6) return { id: "colder", question: `Why does it feel colder than ${deg(T)}?`,
    answer: `The air is ${deg(T)}, but it feels like ${deg(F)}. The wind is blowing at ${Math.round(wind)} ${u.wind}, and moving air usually carries warmth away from your skin.` };

  // Hot and sticky: warm, damp air that feels warmer than it is.
  const hum = num(c.humidity);
  if (tF >= 80 && hum != null && hum >= 60 && F - T >= (u.metric ? 1 : 2)) return { id: "sticky", question: "Why does it feel hot and sticky?",
    answer: `The air is holding a lot of water today: the humidity is ${Math.round(hum)}%. Sweat usually dries slowly in damp air, so ${deg(T)} feels more like ${deg(F)}.` };

  // Windy.
  if (windMph >= 22 || gustMph >= 30) {
    const W = Math.round(wind ?? 0), G = Math.round(gusts ?? 0);
    return { id: "windy", question: "Why is it windy?",
      answer: `Wind is air on the move. It usually flows from where air is squeezed together to where it is spread out. Right now it is moving at ${W} ${u.wind}${G > W ? `, with gusts up to ${G} ${u.wind}` : ""}.` };
  }

  // Clear night: no cloud blanket, and the forecast really does cool before morning.
  if (c.isDay === false && kind === "clear" && (num(c.cloud) == null || c.cloud <= 30)) {
    const night = [];
    for (const h of hours.slice(1)) { if (h.isDay !== false) break; if (num(h.temp) != null) night.push(h.temp); }
    if (night.length) {
      const L = Math.round(Math.min(...night));
      if (T - L >= (u.metric ? 2 : 3)) return { id: "night", question: "Why does it get cooler on a clear night?",
        answer: `There are no clouds tonight to act like a blanket. Warmth from the ground usually drifts up into the sky, so it may cool from ${deg(T)} to about ${deg(L)} by morning.` };
    }
  }
  return null;
}

// The question and its answer as one line (for sharing with a screen reader or a test).
export function whyLine(w, now) {
  const a = why(w, now);
  return a ? `${a.question} ${a.answer}` : null;
}

// ---------------- The button beside the verdict, and the answer under it ----------------
let open = false, shownId = null;

function paint(a) {
  const btn = $("whyBtn"), box = $("whyText");
  if (!btn || !box) return;
  btn.hidden = !a;
  btn.setAttribute("aria-expanded", String(!!a && open));
  box.hidden = !a || !open;
  // The box is a live region: leave the same words alone when the header is drawn again, so they are not read out twice.
  const words = a && open ? `${a.question} ${a.answer}` : "";
  if (box.textContent === words) return;
  box.textContent = "";
  if (a && open) {
    const q = document.createElement("strong");
    q.textContent = a.question;
    box.append(q, " " + a.answer);
  }
}

// Called whenever the header is drawn. `w` is the forecast shown, or null while there is none.
export function renderWhy(w, now) {
  const btn = $("whyBtn");
  if (!btn) return;
  if (!btn.dataset.bound) {
    btn.dataset.bound = "1";
    btn.addEventListener("click", () => { open = !open; paint(btn._why || null); });
  }
  const a = w ? why(w, now) : null;
  // A new kind of answer (another place, other weather) starts closed again.
  if (!a || a.id !== shownId) open = false;
  shownId = a ? a.id : null;
  btn._why = a;
  paint(a);
}
