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

  heading(along = this.along) {
    const from = Math.min(along, Math.max(0, this.length - 20));
    return bearing(this.pointAt(from), this.pointAt(from + 20));
  }

  /** The part of the route that is still to come, from the car on. Or another part. */
  ahead(from = this.along, to = Infinity) {
    const next = this.at.findIndex((x) => x > from), end = this.at.findIndex((x) => x >= to);
    if (next < 0 || from >= to) return [];
    return end < 0 ? [this.pointAt(from), ...this.points.slice(next)] : [this.pointAt(from), ...this.points.slice(next, end), this.pointAt(to)];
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

/** Where to draw the car between two positions. They come about once a second and are a few metres wrong, so the car drives on by
    itself, along the road when there is a route, and small errors are worked off without a hop. Times in seconds. Mirrors Glide.swift. */
export class Glide {
  at = null; course = 0; resting = true;
  #aim = null; #last = 0; #along = 0; #off = [0, 0]; #route = null;

  /** A new position. tracker and along: on the route. speed: null when the phone does not tell. */
  fix({ at, tracker = null, along = 0, speed = null, course }, now) {
    const old = this.#aim, gap = old ? now - old.when : 0, told = speed != null;
    // Measured from two positions that are both a little wrong, so half of the speed before counts too.
    if (!told) speed = gap > 0 && gap < 5 ? ((tracker && old.tracker === tracker ? Math.max(0, along - old.along) : metres(old.at, at)) / gap + old.speed) / (old.speed ? 2 : 1) : 0;
    // Drives on for longer than the usual pause, then waits: in a tunnel nobody knows. A guessed speed holds less long.
    this.#aim = { at, tracker, along, course, speed: Math.min(speed, 70), when: now, reach: told ? 1.5 : Math.min(1.5, gap * 1.3) };
    if (this.resting) this.#last = now;
    this.resting = false;
  }

  /** How far along its road the car is drawn, null beside it. */
  get driven() { return this.#aim?.tracker ? this.#along : null; }

  /** The next picture. */
  frame(now) {
    const aim = this.#aim;
    if (!aim) return;
    const dt = Math.max(0, now - this.#last), age = Math.max(0, now - aim.when), ahead = aim.speed * Math.min(age, aim.reach), step = age < aim.reach ? aim.speed * dt : 0;
    const near = 1 - Math.exp(-dt / 0.6), first = !this.at || dt > 1;
    this.#last = now;
    let goal, course = aim.course;
    if (aim.tracker) {
      const t = aim.tracker, want = Math.min(t.length, aim.along + ahead);
      goal = t.pointAt(want);
      const fresh = this.#route !== t, far = !first && metres(this.at, goal) > 300;
      if (first || far || fresh || Math.abs(want - this.#along) > 300) this.#along = want;
      else {
        const next = this.#along + step + (want - this.#along) * near;
        // A car does not drive backwards because of a wrong guess: it slows down, or waits, almost.
        this.#along = want < this.#along && want > this.#along - 30 ? Math.max(next, this.#along + (step ? step * 0.2 : -2 * dt)) : next;
      }
      const p = t.pointAt(this.#along);
      // From beside the road, or from another road, it moves over.
      if (first || far) this.#off = [0, 0]; else if (fresh) this.#off = [this.at[0] - p[0], this.at[1] - p[1]];
      this.#off = this.#off.map((v) => v * (1 - near));
      this.at = [p[0] + this.#off[0], p[1] + this.#off[1]];
      course = t.heading(this.#along);
    } else {
      goal = walk(aim.at, ahead, aim.course);
      if (first || metres(this.at, goal) > 300) this.at = goal;
      else { const p = walk(this.at, step, aim.course); this.at = [p[0] + (goal[0] - p[0]) * near, p[1] + (goal[1] - p[1]) * near]; }
    }
    this.#route = aim.tracker;
    const turn = (course - this.course + 540) % 360 - 180;
    this.course = (this.course + turn * (first ? 1 : 1 - Math.exp(-dt / 0.25)) + 360) % 360;
    this.resting = age >= aim.reach && metres(this.at, goal) < 0.2 && Math.abs(turn) < 0.5;
  }
}
/** The spot this many metres further in this direction. */
const walk = ([lon, lat], far, course) => [lon + far * Math.sin(course * R) / (111195 * Math.cos(lat * R)), lat + far * Math.cos(course * R) / 111195];

/** How slow a road is: 0 flows, 1 slow, 2 jam, 3 standing, 4 closed. speed: compared to the empty road. */
export const slowness = (speed, closed) => (closed ? 4 : speed >= 0.8 ? 0 : speed >= 0.5 ? 1 : speed >= 0.25 ? 2 : 3);

/** Measured roads, sorted into squares of about 55 m. Their points run the way the cars drive: the two sides of a road are two
    lines in opposite order, so a jam on the other side is not taken for one on this side. Mirrors RouteTraffic.swift. */
export class Roads {
  #cells = new Map();
  constructor(lines = []) {
    const size = 0.0005;
    for (const { level, points } of lines) for (let i = 1; i < points.length; i++) {
      const [a, b] = [points[i - 1], points[i]], steps = Math.max(1, Math.ceil(Math.max(Math.abs(b[0] - a[0]), Math.abs(b[1] - a[1])) / size * 2));
      const piece = { a, b, level, dir: bearing(a, b) };
      for (let s = 0, last; s <= steps; s++) {
        const key = `${Math.floor((a[0] + (b[0] - a[0]) * s / steps) / size)},${Math.floor((a[1] + (b[1] - a[1]) * s / steps) / size)}`;
        if (key === last) continue;
        last = key;
        this.#cells.get(key)?.push(piece) ?? this.#cells.set(key, [piece]);
      }
    }
  }
  get empty() { return !this.#cells.size; }
  /** The level of the nearest road in this direction, -1 when there is none. */
  at(spot, dir) {
    const x = Math.floor(spot[0] / 0.0005), y = Math.floor(spot[1] / 0.0005), kx = 111195 * Math.cos(spot[1] * R), ky = 111195;
    let best = -1, bestOff = 18;
    for (let i = -1; i <= 1; i++) for (let j = -1; j <= 1; j++) for (const p of this.#cells.get(`${x + i},${y + j}`) ?? []) {
      if (Math.abs((p.dir - dir + 540) % 360 - 180) >= 40) continue;
      const ax = (p.a[0] - spot[0]) * kx, ay = (p.a[1] - spot[1]) * ky, dx = (p.b[0] - p.a[0]) * kx, dy = (p.b[1] - p.a[1]) * ky;
      const t = Math.min(1, Math.max(0, -(ax * dx + ay * dy) / Math.max(dx * dx + dy * dy, 1e-9))), off = Math.hypot(ax + t * dx, ay + t * dy);
      if (off < bestOff) { best = p.level; bestOff = off; }
    }
    return best;
  }
}

/** Cuts the route where the traffic on it changes: [{ level, line }]. Measured from the end, so nothing jumps while the car drives. */
/** jams: reported ones. Where a flowing road and a jam both fit, the worse one counts. */
export function paint(line, roads, jams = new Roads()) {
  if (line.length < 2 || (roads.empty && jams.empty)) return [{ level: 0, line }];
  const gap = 15, left = new Array(line.length).fill(0);
  for (let i = line.length - 2; i >= 0; i--) left[i] = left[i + 1] + metres(line[i], line[i + 1]);
  const spots = [];
  for (let n = 0, i = line.length - 1; n * gap <= left[0]; n++) {
    while (i > 1 && left[i - 1] < n * gap) i--;
    const [a, b] = [line[i - 1], line[i]], t = Math.min(1, (n * gap - left[i]) / Math.max(1e-9, left[i - 1] - left[i]));
    const spot = [b[0] + t * (a[0] - b[0]), b[1] + t * (a[1] - b[1])], dir = bearing(a, b);
    spots.push(Math.max(roads.at(spot, dir), jams.at(spot, dir)));
  }
  // In a bend or on a crossing no road fits for a moment. The same colour on both sides goes on through it.
  for (let n = 0; n < spots.length; n++) if (spots[n] < 0) {
    let end = n;
    while (end < spots.length && spots[end] < 0) end++;
    if (n && end < spots.length && end - n <= 4 && spots[n - 1] === spots[end]) spots.fill(spots[end], n, end);
    n = end;
  }
  const level = (m) => Math.max(0, spots[Math.min(spots.length - 1, Math.max(0, Math.round(m / gap)))]);
  const out = [];
  let here = left[0], part = { level: level(here), line: [line[0]] };
  for (let i = 1; i < line.length; i++) {
    // Colours change halfway between two spots.
    for (let n = Math.ceil(here / gap - 0.5) - 1; (n + 0.5) * gap > left[i] && n >= 0; n--) {
      const m = (n + 0.5) * gap, next = level(n * gap);
      if (m >= here || next === part.level) continue;
      const [a, b] = [line[i - 1], line[i]], t = (left[i - 1] - m) / Math.max(1e-9, left[i - 1] - left[i]), cut = [a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])];
      part.line.push(cut); out.push(part);
      part = { level: next, line: [cut] };
    }
    here = left[i];
    part.line.push(line[i]);
  }
  out.push(part);
  return out;
}

/** TomTom's list of jams and closed roads: [{ level, delay, points }]. Single points say nothing about a road. */
export function readJams(reply) {
  return (reply?.incidents ?? []).flatMap(({ geometry: g, properties: p }) => {
    const level = p?.iconCategory === 8 ? 4 : [0, 1, 2, 3][p?.magnitudeOfDelay] || 0;
    return g?.type === "LineString" && g.coordinates.length > 1 && level ? [{ level, delay: p.delay ?? 0, points: g.coordinates }] : [];
  });
}
/** The reported jams that lie on this line, in its direction. */
export function jamsOn(line, jams) {
  const own = new Roads([{ level: 0, points: line }]);
  return jams.filter(({ points }) => { const i = Math.max(1, Math.floor(points.length / 2)); return own.at(points[i], bearing(points[i - 1], points[i])) === 0; });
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
/** The answer of Open-Meteo: the weather now and in the coming hour. Mirrors Weather.swift. now: seconds. Null when it makes no sense.
    Rain at 15:00 means rain between 14:00 and 15:00. So at 14:20 the coming hour lies in the values of 15:00 and 16:00, and the worse one counts. */
export function readWeather(reply, now) {
  const c = reply?.current, h = reply?.hourly;
  if (![h?.time, h?.temperature_2m, h?.weather_code, h?.is_day, h?.precipitation_probability].every(Array.isArray)) return null;
  const coming = h.time.map((t, i) => ({ t, degrees: h.temperature_2m[i], code: h.weather_code[i], day: h.is_day[i] === 1, rain: h.precipitation_probability[i] }))
    .filter((x) => x.t > now && x.t - 3600 < now + 3600);
  if (!coming.length || ![c?.temperature_2m, c?.weather_code, ...coming.flatMap((x) => [x.degrees, x.code])].every(Number.isFinite)) return null;
  const near = coming.reduce((a, b) => (Math.abs(b.t - now - 3600) < Math.abs(a.t - now - 3600) ? b : a)), rain = coming.map((x) => x.rain).filter(Number.isFinite);
  // `|| 0` turns -0 into 0.
  return { now: { degrees: Math.round(c.temperature_2m) || 0, code: c.weather_code, day: c.is_day === 1 },
    next: { degrees: Math.round(near.degrees) || 0, code: Math.max(...coming.map((x) => x.code)), day: near.day }, rain: rain.length ? Math.max(...rain) : null };
}
/** The codes of the World Meteorological Organization, as Open-Meteo lists them: the name and the picture. */
export function sky({ code, day }) {
  if (code <= 1) return ["Clear", day ? "sun" : "moon"];
  if (code === 2) return ["Partly cloudy", day ? "sunny" : "moony"];
  if (code === 45 || code === 48) return ["Fog", "fog"];
  if (code >= 51 && code <= 57) return ["Drizzle", "drizzle"];
  if ([65, 67, 82].includes(code)) return ["Heavy rain", "heavy"];
  if ((code >= 61 && code <= 66) || code === 80 || code === 81) return ["Rain", "rain"];
  if ((code >= 71 && code <= 77) || code === 85 || code === 86) return ["Snow", "snow"];
  if (code >= 95 && code <= 99) return ["Thunderstorm", "storm"];
  return ["Cloudy", "cloud"];
}
export const clock = (s) => `${Math.floor(Math.max(0, s) / 60)}:${String(Math.floor(Math.max(0, s) % 60)).padStart(2, "0")}`;
/** Keeps what a phone can dial. Null when nothing useful is left. */
export function dialable(text) {
  const n = text.replace(/[^\d+*#]/g, "").replace(/(?!^)\+/g, "");
  return n.replace(/\D/g, "").length >= 3 ? n : null;
}
