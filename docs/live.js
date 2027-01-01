// Friends on the map: what is sent, what a friend's record means, who fell behind. Pure, mirrors the top half of `Shotgun/Live.swift`: change both.
import { metres } from "./nav.js";

/** Seen from above, in points: width, length, corner, start and end of the glass, and of a loading bed. Our own drawings. */
export const SHAPES = { hatch: ["Hatchback", 18, 34, 7, 11, 30], sedan: ["Sedan", 18, 40, 7, 13, 31], suv: ["SUV", 20, 38, 6, 11, 35], van: ["MPV", 20, 42, 5, 8, 39], pickup: ["Pickup", 20, 43, 5, 10, 21, 24, 41], sport: ["Sports car", 19, 38, 9, 16, 29] };
export const COLOURS = { blue: ["Blue", "#2f7bf0"], red: ["Red", "#e5352d"], green: ["Green", "#1f9e3a"], yellow: ["Yellow", "#f2b705"], orange: ["Orange", "#f07b12"], purple: ["Purple", "#8b5cf6"], white: ["White", "#f2f2f4"], black: ["Black", "#2b2d33"] };
const own = (list, key, other) => (Object.hasOwn(list, key) ? key : other);
/** 300 m around Home no place is sent. */
export const HOME = 300;
/** Seconds without moving until a car counts as parked. A red light and a short jam are shorter. */
export const PARKED = 300;

/** Decides when a position goes out. Nothing before the first drive, then every 10 seconds on the move, once a minute at a red light, and one last time when parked. */
export class Beacon {
  constructor() { this.moved = null; this.sent = null; this.goal = null; }
  /** here: { at, accuracy, speed in m/s, when in ms }. Returns the record to send, or null. */
  next(here, course, home, look, goal) {
    if (!(here.accuracy <= 100)) return null;
    if (here.speed >= 2.5) this.moved = here.when;
    if (this.moved == null) return null;
    const drives = here.when - this.moved < PARKED * 1000, since = this.sent ? here.when - this.sent.when : Infinity, key = drives && goal ? `${goal.name} ${goal.at}` : "";
    const due = !drives || since >= 60000 || (since >= 10000 && (key !== this.goal || metres(this.sent.at, here.at) > 30));
    if (!due) return null;
    this.sent = { at: here.at, when: here.when }; this.goal = key;
    const at = Math.round((drives ? here.when : this.moved) / 1000);
    if (!drives) this.moved = null;
    return { at, drives: drives ? 1 : 0, shape: own(SHAPES, look.shape, "hatch"), colour: own(COLOURS, look.colour, "blue"),
      ...(home && metres(home, here.at) < HOME ? {} : { lat: Math.round(here.at[1] * 1e5), lon: Math.round(here.at[0] * 1e5), course: ((Math.round(course || 0) % 360) + 360) % 360 }),
      ...(key ? { goal: [...goal.name].slice(0, 60).join("") || "A place", goalLat: Math.round(goal.at[1] * 1e5), goalLon: Math.round(goal.at[0] * 1e5) } : {}) };
  }
}
const spot = (lat, lon) => (Number.isInteger(lat) && Number.isInteger(lon) && Math.abs(lat) <= 9e6 && Math.abs(lon) <= 18e6 ? [lon / 1e5, lat / 1e5] : null);
/** What a friend sent, or null when it makes no sense. */
export function readCar(d) {
  if (!d || !Number.isInteger(d.at)) return null;
  const goal = spot(d.goalLat, d.goalLon);
  return { when: d.at, drives: d.drives === 1, shape: own(SHAPES, d.shape, "hatch"), colour: own(COLOURS, d.colour, "blue"), at: spot(d.lat, d.lon), course: Number(d.course) || 0, goal: goal && { name: String(d.goal || "A place").slice(0, 60), at: goal } };
}
const ago = (s) => (s < 3600 ? `${Math.max(1, Math.round(s / 60))} min` : s < 86400 ? `${Math.round(s / 3600)} h` : `${Math.round(s / 86400)} d`);
/** now in seconds. A phone without signal must not look like a car that drives. */
export const isLive = (car, now) => !!car?.drives && now - car.when < 180;
export function status(car, now) {
  if (!car) return "Not sharing";
  if (isLive(car, now)) return car.at ? "Driving now" : "Driving near home";
  return `${car.drives ? "Last seen" : "Parked"} ${ago(now - car.when)} ago`;
}
/** Old positions leave the map. */
export const onMap = (car, now) => !!car?.at && now - car.when < 43200;

/** Says when somebody with the same destination falls back or stops. Each thing once. */
export class Pack {
  constructor() { this.near = new Set(); this.told = new Set(); this.stood = new Set(); }
  /** cars: [{ uid, name, car }]. Returns a sentence or null. */
  hint(at, goal, cars, now) {
    if (!goal) { this.near.clear(); this.told.clear(); this.stood.clear(); return null; }
    for (const { uid, name, car } of cars) {
      if (!car?.at || now - car.when > 3600) continue;
      const left = metres(car.at, goal), behind = left - metres(at, goal), who = name.replaceAll("_", " ");
      // A parked car no longer says where it was going.
      if (car.drives ? !car.goal || metres(car.goal.at, goal) > 200 : !this.near.has(uid)) continue;
      if (left < 300) continue;
      if (behind < 1500) { if (car.drives) this.near.add(uid); this.told.delete(uid); }
      if (car.drives) this.stood.delete(uid); else if (!this.stood.has(uid)) { this.stood.add(uid); return `${who} has stopped`; }
      // Who starts somewhere else was never near, and did not fall behind.
      if (behind > 2000 && this.near.has(uid) && !this.told.has(uid)) { this.told.add(uid); return `${who} is ${Math.round(behind / 1000)} kilometres behind`; }
    }
    return null;
  }
}
/** Seconds until the next look. The free plan gives 50,000 reads a day to all of us, and each look costs two for each friend. */
export const pause = (cars, now, reads) => (reads > 12000 ? 300 : reads > 8000 || !cars.some((c) => isLive(c, now)) ? 60 : 10);
/** Between two looks a car glides from where it was to where it is. t from 0 to 1. */
export function between(a, b, t) {
  if (!a || metres(a.at, b.at) > 1000) return b;
  const k = Math.min(1, Math.max(0, t)), turn = ((b.course - a.course + 540) % 360) - 180;
  return { at: [a.at[0] + (b.at[0] - a.at[0]) * k, a.at[1] + (b.at[1] - a.at[1]) * k], course: (a.course + turn * k + 360) % 360 };
}
