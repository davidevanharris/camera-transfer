// Gets a new forecast by itself when the internet comes back, without asking again and again:
// at most one try every 30 seconds, however often the connection comes and goes.
export const RETRY_GAP_MS = 30e3;

// True when a try is allowed now. `last` is when the last try was made (null for never).
export const mayRetry = (now, last, gap = RETRY_GAP_MS) => last == null || now - last >= gap || now < last;

// True when the forecast on screen is worth fetching again: there is none, it is a saved or pretend one,
// or it is older than `staleMs`.
export function wantsRetry(w, now, staleMs = 15 * 60e3) {
  if (!w) return true;
  if (w.errors && w.errors.forecast) return true;
  if (w.source && w.source !== "live") return true;
  return typeof w.fetchedAt === "number" && now - w.fetchedAt > staleMs;
}

// Returns a function to call each time the internet comes back. It calls `go` when `wanted()` is true,
// and never more than once per `gap`. `clock` gives the time now in milliseconds.
export function backOnline(go, wanted, clock = () => Date.now(), gap = RETRY_GAP_MS) {
  let last = null;
  return () => {
    const now = clock();
    if (!mayRetry(now, last, gap) || !wanted()) return false;
    last = now;
    go();
    return true;
  };
}
