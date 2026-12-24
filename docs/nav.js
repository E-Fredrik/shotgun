// Route maths and wording. No page, no network, so node can test it.

const R = Math.PI / 180;

export function metres([aLon, aLat], [bLon, bLat]) {
  const h = Math.sin((bLat - aLat) * R / 2) ** 2 + Math.cos(aLat * R) * Math.cos(bLat * R) * Math.sin((bLon - aLon) * R / 2) ** 2;
  return 2 * 6371000 * Math.asin(Math.min(1, Math.sqrt(h)));
}

export function bearing([aLon, aLat], [bLon, bLat]) {
  const d = (bLon - aLon) * R;
  const y = Math.sin(d) * Math.cos(bLat * R);
  const x = Math.cos(aLat * R) * Math.sin(bLat * R) - Math.sin(aLat * R) * Math.cos(bLat * R) * Math.cos(d);
  return (Math.atan2(y, x) / R + 360) % 360;
}

/** Follows positions along one OSRM route and says what comes next. names: the stops on the way, without the end. */
export class Tracker {
  constructor(route, names = []) {
    this.points = route.geometry.coordinates;
    this.at = [0];
    for (let i = 1; i < this.points.length; i++) this.at.push(this.at[i - 1] + metres(this.points[i - 1], this.points[i]));
    this.length = this.at.at(-1);
    this.duration = route.duration;
    this.along = 0;
    this.index = 0;
    this.last = this.mark = this.dir = null;
    const total = route.legs.reduce((n, l) => n + l.steps.reduce((m, s) => m + s.distance, 0), 0) || 1;
    this.start = instruction(route.legs[0].steps[0]);
    this.steps = [];
    this.stops = [];
    this.roads = [];
    let start = 0;
    for (const [n, leg] of route.legs.entries()) {
      for (const s of leg.steps) {
        const { type, modifier } = s.maneuver, at = start * this.length / total, last = n === route.legs.length - 1;
        this.roads.push({ start: at, name: s.name || s.ref || "" });
        if (type === "arrive" && !last) {
          this.steps.push({ text: `Arrive at ${names[n]}`, icon: "flag", start: at });
          this.stops.push({ name: names[n], start: at });
        } else if (!["depart", "new name", "notification", "exit roundabout", "exit rotary"].includes(type) && !(type === "continue" && modifier === "straight")) {
          // A road that only changes its name needs no action.
          this.steps.push({ text: instruction(s), icon: icon(s), start: at });
        }
        start += s.distance;
      }
    }
    if (this.steps.at(-1)?.icon !== "flag" || this.steps.at(-1).start < this.length - 1) this.steps.push({ text: "Arrive at your destination", icon: "flag", start: this.length });
  }

  update(here) {
    // Direction of travel, from points far enough apart that GPS error does not decide it.
    if (!this.mark) this.mark = here;
    else if (metres(this.mark, here) > 20) { this.dir = bearing(this.mark, here); this.mark = here; }
    // Progress can only grow by about as much as the car moved. Otherwise the far side of a divided road,
    // a few metres away but after a U-turn, looks just as close as the right side.
    const reach = this.last ? metres(this.last, here) * 1.5 + 25 : this.length;
    this.last = here;
    let hit = this.#nearest(here, this.along - 40, this.along + reach);
    if (hit.off > 40) {
      const anywhere = this.#nearest(here, 0, this.length);
      if (anywhere.off < 25) hit = anywhere;
    } else if (hit.against) {
      // Driving back along the road just came from: probably past a U-turn that was missed here.
      const back = this.#nearest(here, this.along, this.along + 600);
      if (!back.against && back.off < 25) hit = back;
    }
    if (Number.isFinite(hit.off)) this.along = hit.along;
    // A turn stays on screen until it is behind the car. Waiting at the line must not flip between two turns.
    while (this.index < this.steps.length - 1 && this.along > this.steps[this.index].start + 8) this.index++;
    while (this.index > 0 && this.along < this.steps[this.index - 1].start - 40) this.index--;
    const i = this.index;
    const step = this.steps[i], then = this.steps[i + 1];
    const left = Math.max(0, this.length - this.along);
    // Reached stops leave the list.
    let reached = null;
    while (this.stops.length && this.along > this.stops[0].start - 25) reached = this.stops.shift();
    return {
      road: this.roads.findLast((r) => r.start <= this.along + 5)?.name ?? "",
      reached, index: i, step, toStep: Math.max(0, step.start - this.along), off: hit.off, point: hit.point, wrongWay: hit.against,
      // Two turns close together: the driver has to pick the lane for the second one now.
      then: then && then.start - step.start < 250 ? then : null,
      left, time: this.duration * left / Math.max(1, this.length), heading: this.heading(),
    };
  }

  heading() {
    const from = Math.min(this.along, Math.max(0, this.length - 20));
    return bearing(this.pointAt(from), this.pointAt(from + 20));
  }

  /** The part of the route that is still to come, from the car on. */
  ahead() {
    const next = this.at.findIndex((x) => x > this.along);
    return next < 0 ? [] : [this.pointAt(this.along), ...this.points.slice(next)];
  }

  pointAt(d) {
    d = Math.min(Math.max(0, d), this.length);
    const i = Math.max(1, this.at.findIndex((x) => x >= d));
    const t = (d - this.at[i - 1]) / Math.max(1e-9, this.at[i] - this.at[i - 1]);
    const [a, b] = [this.points[i - 1], this.points[i]];
    return [a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])];
  }

  #nearest(here, from, to) {
    let best = { off: Infinity, along: this.along, point: here, against: false }, bestCost = Infinity;
    const kx = 111195 * Math.cos(here[1] * R), ky = 111195;
    for (let i = 1; i < this.points.length; i++) {
      if (this.at[i] < from || this.at[i - 1] > to) continue;
      const [a, b] = [this.points[i - 1], this.points[i]];
      const ax = (a[0] - here[0]) * kx, ay = (a[1] - here[1]) * ky, dx = (b[0] - a[0]) * kx, dy = (b[1] - a[1]) * ky;
      const size = this.at[i] - this.at[i - 1];
      // Stay inside the allowed stretch, also in the middle of a long straight piece.
      const low = Math.max(0, (from - this.at[i - 1]) / Math.max(1e-9, size)), high = Math.min(1, (to - this.at[i - 1]) / Math.max(1e-9, size));
      const t = Math.min(high, Math.max(low, -(ax * dx + ay * dy) / Math.max(dx * dx + dy * dy, 1e-9)));
      const off = Math.hypot(ax + t * dx, ay + t * dy), along = this.at[i - 1] + t * size;
      const turn = this.dir == null ? 0 : Math.abs((bearing(a, b) - this.dir + 540) % 360 - 180);
      const against = turn > 120;
      const cost = off + (against ? 30 : 0) + 0.05 * Math.abs(along - this.along);
      if (cost < bestCost) { bestCost = cost; best = { off, along, against, point: [a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])] }; }
    }
    return best;
  }
}

const sideOf = (m = "") => (m.includes("left") ? "left" : m.includes("right") ? "right" : "");
const nth = (n) => ["", "1st", "2nd", "3rd"][n] || `${n}th`;

export function instruction(s) {
  const m = s.maneuver, side = sideOf(m.modifier);
  // Signs on toll roads read "8: Sidoarjo, Malang". The first two places are enough.
  const signs = (s.destinations || "").replace(/^[^:]*: /, "").split(", ").slice(0, 2).join(" and ");
  const road = s.name || s.ref || "";
  const onto = road ? ` onto ${road}` : "", toward = signs ? ` toward ${signs}` : onto;
  switch (m.type) {
    case "depart": return `Head ${["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"][Math.round((m.bearing_after ?? 0) / 45) % 8]}${road ? ` on ${road}` : ""}`;
    case "arrive": return "Arrive at your destination";
    case "roundabout": case "rotary": case "roundabout turn":
      return m.exit ? `At the roundabout take the ${nth(m.exit)} exit${toward}` : `Go through the roundabout${toward}`;
    case "on ramp": return `Take the ramp${side ? ` on the ${side}` : ""}${toward}`;
    case "off ramp": return `Take the exit${side ? ` on the ${side}` : ""}${toward}`;
    case "merge": return `Merge${side ? ` ${side}` : ""}${toward}`;
    case "fork": return `Keep ${side || "straight"}${toward}`;
  }
  if (m.modifier === "uturn") return "Make a U-turn" + onto;
  if (m.modifier === "straight" || !side) return "Go straight" + onto;
  return `${m.modifier.startsWith("slight") ? "Bear" : m.modifier.startsWith("sharp") ? "Turn sharp" : "Turn"} ${side}${onto}`;
}

/** Icon name. The page mirrors "-left" versions of the same drawing. */
export function icon(s) {
  const m = s.maneuver, side = sideOf(m.modifier);
  if (m.type === "arrive") return "flag";
  if (["roundabout", "rotary", "roundabout turn"].includes(m.type)) return s.driving_side === "left" ? "round-left" : "round-right";
  if (m.modifier === "uturn") return s.driving_side === "left" ? "uturn-right" : "uturn-left";
  if (!side) return "up";
  return (m.modifier.startsWith("slight") || ["fork", "merge", "on ramp", "off ramp"].includes(m.type) ? "slight-" : "turn-") + side;
}

/** Speaks up to three times per turn: far, get ready, now. */
export class Announcer {
  #index = -1; #stage = 0;
  phrase({ index, step, toStep, then }, speed) {
    if (index !== this.#index) { this.#index = index; this.#stage = 0; }
    const want = toStep <= Math.max(35, speed * 4) ? 3 : toStep <= Math.max(250, speed * 18) ? 2 : 1;
    if (want <= this.#stage) return null;
    this.#stage = want;
    return (want === 3 ? step.text : `In ${spoken(toStep)}, ${step.text}`) + (want > 1 && then ? `, then ${then.text}` : "");
  }
}

const round = (m) => (m < 100 ? Math.round(m / 10) * 10 : Math.round(m / 50) * 50);
export const distance = (m) => (m >= 10000 ? `${Math.round(m / 1000)} km` : m >= 950 ? `${(m / 1000).toFixed(1)} km` : `${round(Math.max(0, m))} m`);
export function spoken(m) {
  if (m < 950) return `${round(Math.max(0, m))} metres`;
  const km = Math.round(m / 100) / 10;
  return km === 1 ? "1 kilometre" : `${km} kilometres`;
}
export function duration(s) {
  const min = Math.max(1, Math.round(s / 60));
  return min < 60 ? `${min} min` : `${Math.floor(min / 60)} h${min % 60 ? ` ${min % 60} min` : ""}`;
}
/** A link copied from Google Maps. The numbers after 3d and 4d are the place, the ones after @ only the middle of the map. */
export function googlePlace(text) {
  let url;
  try { url = new URL(text.match(/https:\/\/\S+/)?.[0]); } catch { return null; }
  if (!/^([a-z0-9-]+\.)*google\.(com|co\.[a-z]{2}|[a-z]{2})$/.test(url.hostname) || !url.pathname.startsWith("/maps/")) return null;
  const at = [...url.href.matchAll(/!3d(-?\d{1,2}\.\d+)!4d(-?\d{1,3}\.\d+)/g)].at(-1);
  if (!at || Math.abs(at[1]) > 90 || Math.abs(at[2]) > 180) return null;
  let name = "";
  try { name = decodeURIComponent((url.pathname.match(/^\/maps\/place\/([^/]+)/)?.[1] ?? "").replaceAll("+", " ")); } catch {}
  return { name: name.slice(0, 120) || "Place from Google Maps", detail: "Google Maps", at: [Number(at[2]), Number(at[1])] };
}
export const clock = (s) => `${Math.floor(Math.max(0, s) / 60)}:${String(Math.floor(Math.max(0, s) % 60)).padStart(2, "0")}`;
/** Keeps what a phone can dial. Null when nothing useful is left. */
export function dialable(text) {
  const n = text.replace(/[^\d+*#]/g, "").replace(/(?!^)\+/g, "");
  return n.replace(/\D/g, "").length >= 3 ? n : null;
}
