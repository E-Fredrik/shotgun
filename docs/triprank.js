// TripRank: a score for every drive, a season every month, and friends. The top half is pure and mirrors DriveScore.swift: change both.

/** One drive. brakes, bolts: hard braking and hard acceleration. fast: metres above the limit. */
const PAUSE = 600000;
export class Recorder {
  constructor(old = null) { this.trip = old; this.last = null; this.quiet = 0; }
  /** at: [lon, lat], speed in metres per second or null, far(a, b): metres between two places. */
  add({ at, accuracy, speed, when }, limit, far) {
    const before = this.last;
    if (!(accuracy <= 50) || speed == null) return;
    if (before && this.trip && when - before.when >= 800 && when - before.when <= 3000 && when > this.quiet) {
      const push = (speed - before.speed) / ((when - before.when) / 1000);
      if (push <= -3.5 && before.speed >= 5) { this.trip.brakes++; this.quiet = when + 10000; } else if (push >= 3) { this.trip.bolts++; this.quiet = when + 10000; }
    }
    if (speed < 2.5) { if (before) this.last = { ...before, speed, when, slow: before.slow ?? before.when }; return; }
    if (this.trip && when - this.trip.end >= 0 && when - this.trip.end <= PAUSE) {
      if (before) {
        const step = far(before.at, at), seconds = (when - (before.slow ?? before.when)) / 1000;
        if (seconds > 0 && step / seconds < 70) { this.trip.metres += step; if (speed * 3.6 > limit + 5) this.trip.fast += step; }
      }
      this.trip.end = when;
    } else {
      if (speed < 4.2) return;
      this.trip = { start: when, end: when, metres: 0, top: 0, brakes: 0, bolts: 0, fast: 0 };
    }
    this.trip.top = Math.max(this.trip.top, Math.round(speed * 3.6));
    this.last = { at, speed, when };
  }
}

/** 100 is calm. Short drives are not punished harder than one of 5 km. */
export function score({ metres, brakes = 0, bolts = 0, fast = 0 }) {
  const jerks = (brakes * 6 + bolts * 4) * 10 / Math.max(5, metres / 1000), speeding = metres > 0 ? fast / metres * 80 : 0;
  return Math.max(0, Math.round(100 - Math.min(60, jerks) - Math.min(40, speeding)));
}
/** Ten points for each kilometre driven without a mistake. */
export const points = (t) => Math.round(t.metres / 1000 * score(t) / 10);
export const TIERS = [["Bronze", 0], ["Silver", 1000], ["Gold", 3000], ["Platinum", 6000], ["Diamond", 12000]];
export function tier(n) { const i = TIERS.findLastIndex(([, least]) => n >= least); return { name: TIERS[i][0], next: TIERS[i + 1]?.[1] ?? null, nextName: TIERS[i + 1]?.[0] ?? null }; }
export const monthOf = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}`;
export const daysLeft = (d) => new Date(d.getFullYear(), d.getMonth() + 1, 0).getDate() - d.getDate();
/** What the friends see. Nothing about places. */
export function season(trips, now) {
  const mine = trips.filter((t) => monthOf(new Date(t.start)) === monthOf(now) && t.metres >= 300), metres = mine.reduce((n, t) => n + t.metres, 0);
  return { month: monthOf(now), metres: Math.round(metres), trips: mine.length, score: metres ? Math.round(mine.reduce((n, t) => n + score(t) * t.metres, 0) / metres) : 0, points: mine.reduce((n, t) => n + points(t), 0) };
}
/** by: points | metres | trips | score. Somebody whose season is an old one starts at zero. */
export function board(players, by, month) {
  return players.map((p) => (p.month === month ? p : { ...p, month, metres: 0, trips: 0, score: 0, points: 0 })).sort((a, b) => b[by] - a[by] || b.points - a.points || a.name.localeCompare(b.name));
}
export const LETTERS = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
export const newCode = () => Array.from(crypto.getRandomValues(new Uint8Array(8)), (n) => LETTERS[n % 32]).join("");
/** What a person types or pastes, also a whole link. */
export function readCode(text) {
  const from = /[?&#]friend=([A-Za-z0-9-]+)/.exec(text)?.[1] ?? text, code = from.toUpperCase().replace(/[^A-Z0-9]/g, "");
  return /^[A-HJ-NP-Z2-9]{8}$/.test(code) ? code : null;
}

// ---------- Friends, on Firebase through its web addresses ----------
// These two name the project. They are no secrets: what is allowed stands in firebase/firestore.rules.
export const PROJECT = "shotgun-drive-4ce049", KEY = "AIzaSyAYph6bY_niB7EzHObl_NubVBnYpW8eIME";
const plain = (f = {}) => Object.fromEntries(Object.entries(f).map(([k, v]) => [k, v.integerValue != null ? Number(v.integerValue) : v.doubleValue ?? v.stringValue ?? ""]));
const wrap = (o) => ({ fields: Object.fromEntries(Object.entries(o).map(([k, v]) => [k, typeof v === "number" ? { integerValue: String(v) } : { stringValue: v }])) });
const last = (d) => d.name.split("/").at(-1);

export class Friends {
  /** keep: { get(), set(login or null) } saves the login. */
  constructor(keep, fetcher = (...a) => fetch(...a)) { this.keep = keep; this.fetch = fetcher; this.token = null; this.root = `projects/${PROJECT}/databases/(default)/documents`; }
  get joined() { return !!this.keep.get()?.code; }
  get uid() { return this.keep.get()?.uid; }

  async ask(url, options = {}) {
    const r = await this.fetch(url, { ...options, signal: AbortSignal.timeout(15000), referrerPolicy: "strict-origin-when-cross-origin" }).catch(() => { throw new Error("offline"); });
    const json = await r.json().catch(() => ({}));
    if (!r.ok) throw Object.assign(new Error(json.error?.status ?? json.error?.message ?? "failed"), { status: r.status });
    return json;
  }
  async signedIn() {
    if (this.token?.until > Date.now()) return this.token.id;
    const old = this.keep.get();
    if (old?.refresh) {
      const t = await this.ask(`https://securetoken.googleapis.com/v1/token?key=${KEY}`, { method: "POST", body: new URLSearchParams({ grant_type: "refresh_token", refresh_token: old.refresh }) });
      this.token = { id: t.id_token, until: Date.now() + (t.expires_in - 60) * 1000 }; this.keep.set({ ...old, refresh: t.refresh_token });
    } else {
      const t = await this.ask(`https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=${KEY}`, { method: "POST", headers: { "Content-Type": "application/json" }, body: '{"returnSecureToken":true}' });
      this.token = { id: t.idToken, until: Date.now() + (t.expiresIn - 60) * 1000 }; this.keep.set({ uid: t.localId, refresh: t.refreshToken });
    }
    return this.token.id;
  }
  async docs(path, options = {}) {
    const id = await this.signedIn();
    return this.ask(`https://firestore.googleapis.com/v1/${this.root}${path}`, { ...options, headers: { Authorization: `Bearer ${id}`, ...(options.body ? { "Content-Type": "application/json" } : {}) } });
  }
  commit(...writes) { return this.docs(":commit", { method: "POST", body: JSON.stringify({ writes }) }); }
  name(path) { return `${this.root}/${path}`; }

  async join(profile, now) {
    await this.signedIn();
    for (let n = 0; ; n++) {
      const code = newCode();
      try {
        await this.commit({ update: { name: this.name(`codes/${code}`), ...wrap({ uid: this.uid }) }, currentDocument: { exists: false } }, { update: { name: this.name(`players/${this.uid}`), ...wrap({ ...profile, code, ...now }) } });
        this.keep.set({ ...this.keep.get(), code, ...profile });
        return;
      } catch (e) { if (n >= 2 || e.status !== 409) throw e; }
    }
  }
  publish(now) { const { code, name, car } = this.keep.get(); return this.commit({ update: { name: this.name(`players/${this.uid}`), ...wrap({ name, car, code, ...now }) } }); }
  /** Returns "self", "unknown" or "sent". */
  async invite(code) {
    const owner = await this.docs(`/codes/${code}`).catch((e) => { if (e.status === 404) return null; throw e; });
    if (!owner) return "unknown";
    const uid = plain(owner.fields).uid;
    if (uid === this.uid) return "self";
    await this.commit({ update: { name: this.name(`players/${uid}/requests/${this.uid}`), ...wrap({ name: this.keep.get().name }) } });
    return "sent";
  }
  accept(uid) {
    return this.commit({ update: { name: this.name(`players/${this.uid}/friends/${uid}`), fields: {} } }, { update: { name: this.name(`players/${uid}/friends/${this.uid}`), fields: {} } }, { delete: this.name(`players/${this.uid}/requests/${uid}`) });
  }
  decline(uid) { return this.commit({ delete: this.name(`players/${this.uid}/requests/${uid}`) }); }
  remove(uid) { return this.commit({ delete: this.name(`players/${this.uid}/friends/${uid}`) }, { delete: this.name(`players/${uid}/friends/${this.uid}`) }); }
  async load() {
    await this.signedIn();
    const [friends, requests] = await Promise.all(["friends", "requests"].map((box) => this.docs(`/players/${this.uid}/${box}?pageSize=100`).then((r) => r.documents ?? [])));
    // Somebody who left is still in the list, but can not be read any more.
    const players = await Promise.all(friends.map((d) => this.docs(`/players/${last(d)}`).then((p) => ({ uid: last(p), ...plain(p.fields) }), (e) => { if (e.status === 403 || e.status === 404) return null; throw e; })));
    return { players: players.filter(Boolean), requests: requests.map((d) => ({ uid: last(d), ...plain(d.fields) })) };
  }
  /** Takes everything off the server. */
  async leave() {
    const { code } = this.keep.get() ?? {};
    if (!code) return;
    const [friends, requests] = await Promise.all(["friends", "requests"].map((box) => this.docs(`/players/${this.uid}/${box}?pageSize=100`).then((r) => r.documents ?? [])));
    await this.commit({ delete: this.name(`codes/${code}`) }, { delete: this.name(`players/${this.uid}`) },
      ...friends.flatMap((d) => [{ delete: this.name(`players/${this.uid}/friends/${last(d)}`) }, { delete: this.name(`players/${last(d)}/friends/${this.uid}`) }]), ...requests.map((d) => ({ delete: this.name(`players/${this.uid}/requests/${last(d)}`) })));
    this.keep.set(null); this.token = null;
  }
}
