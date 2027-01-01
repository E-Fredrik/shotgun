import { leaked, nameTrouble, tidyName } from "./password.js";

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
/** Phone and browser each count their own drives. Together they are one driver. */
export function total(seasons, month) {
  const all = seasons.filter((s) => s.month === month), add = (k) => all.reduce((n, s) => n + s[k], 0), metres = add("metres");
  return { month, metres, trips: add("trips"), score: metres ? Math.round(all.reduce((n, s) => n + s.score * s.metres, 0) / metres) : 0, points: add("points") };
}
/** A username that was typed, or the one in a link. */
export const readFriend = (text) => tidyName(/[?&#]friend=([A-Za-z0-9_]+)/.exec(text)?.[1] ?? text);

// ---------- Account and friends, on Firebase through its web addresses ----------
// These two name the project. They are no secrets: what is allowed stands in firebase/firestore.rules.
export const PROJECT = "shotgun-drive-4ce049", KEY = "AIzaSyAYph6bY_niB7EzHObl_NubVBnYpW8eIME";
const plain = (f = {}) => Object.fromEntries(Object.entries(f).map(([k, v]) => [k, v.integerValue != null ? Number(v.integerValue) : v.doubleValue ?? v.stringValue ?? ""]));
const wrap = (o) => ({ fields: Object.fromEntries(Object.entries(o).map(([k, v]) => [k, typeof v === "number" ? { integerValue: String(v) } : { stringValue: v }])) });
const last = (d) => d.name.split("/").at(-1);


export class Friends {
  /** keep: { get(), set(login or null) } saves the login: uid, refresh, email, verified, and name and car once there is a username. Never the password. */
  constructor(keep, device, fetcher = (...a) => fetch(...a)) { this.keep = keep; this.device = device; this.fetch = fetcher; this.token = null; this.root = `projects/${PROJECT}/databases/(default)/documents`; }
  get me() { return this.keep.get(); }
  get uid() { return this.me?.uid; }
  /** Logged in and with a username. */
  get joined() { return !!this.me?.name; }

  // ----- Requests
  async ask(url, options = {}) {
    const r = await this.fetch(url, { ...options, signal: AbortSignal.timeout(15000), referrerPolicy: "strict-origin-when-cross-origin" }).catch(() => { throw Object.assign(new Error("offline"), { code: "offline" }); });
    const json = await r.json().catch(() => ({}));
    if (r.ok) return json;
    const code = /^[A-Z_]+/.exec(json.error?.message ?? "")?.[0];
    throw Object.assign(new Error(json.error?.message ?? "failed"), { status: r.status, code: code?.includes("_") ? code : json.error?.status });
  }
  id(action, body) { return this.ask(`https://identitytoolkit.googleapis.com/v1/accounts:${action}?key=${KEY}`, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) }); }
  keepLogin(t, more = {}) { this.token = { id: t.idToken, until: Date.now() + (t.expiresIn - 60) * 1000 }; this.keep.set({ ...this.me, uid: t.localId, refresh: t.refreshToken, ...more }); }
  async signedIn() {
    if (this.token?.until > Date.now()) return this.token.id;
    if (!this.me?.refresh) throw Object.assign(new Error("logged out"), { code: "LOGGED_OUT" });
    try {
      const t = await this.ask(`https://securetoken.googleapis.com/v1/token?key=${KEY}`, { method: "POST", body: new URLSearchParams({ grant_type: "refresh_token", refresh_token: this.me.refresh }) });
      this.token = { id: t.id_token, until: Date.now() + (t.expires_in - 60) * 1000 }; this.keep.set({ ...this.me, refresh: t.refresh_token });
    } catch (e) {
      // The password was changed on another phone, or the account is gone.
      if (e.status !== 400) throw e;
      this.logOut(); throw Object.assign(new Error("logged out"), { code: "LOGGED_OUT" });
    }
    return this.token.id;
  }
  async docs(path, options = {}) {
    const id = await this.signedIn();
    return this.ask(`https://firestore.googleapis.com/v1/${this.root}${path}`, { ...options, headers: { Authorization: `Bearer ${id}`, ...(options.body ? { "Content-Type": "application/json" } : {}) } });
  }
  commit(...writes) { return this.docs(":commit", { method: "POST", body: JSON.stringify({ writes }) }); }
  name(path) { return `${this.root}/${path}`; }
  list(box) { return this.docs(`/players/${this.uid}/${box}?pageSize=100`).then((r) => r.documents ?? []); }

  // ----- Account
  /** Works before there is an account. */
  async isFree(name) {
    try { const d = await this.ask(`https://firestore.googleapis.com/v1/${this.root}/usernames/${name}?key=${KEY}`); return plain(d.fields).uid === this.uid; }
    catch (e) { if (e.status === 404) return true; throw e; }
  }
  async register({ name, car, email, password }, now) {
    if (nameTrouble(name)) throw Object.assign(new Error("name"), { code: "BAD_NAME" });
    if (!await this.isFree(name)) throw Object.assign(new Error("taken"), { code: "NAME_TAKEN" });
    if (await leaked(password)) throw Object.assign(new Error("leaked"), { code: "LEAKED" });
    this.keepLogin(await this.id("signUp", { email, password, returnSecureToken: true }), { email, verified: false });
    this.sendCheck().catch(() => {});
    await this.claim(name, car, now);
  }
  /** Takes a username, the first one or another one. Both sides change in one step, or nothing does. */
  async claim(name, car, now) {
    const old = this.me.name, writes = [{ update: { name: this.name(`players/${this.uid}`), ...wrap({ name, car, ...now }) } }];
    if (name !== old) writes.unshift({ update: { name: this.name(`usernames/${name}`), ...wrap({ uid: this.uid }) }, currentDocument: { exists: false } });
    if (old && name !== old) writes.push({ delete: this.name(`usernames/${old}`) });
    await this.commit(...writes).catch((e) => { throw e.status === 409 ? Object.assign(e, { code: "NAME_TAKEN" }) : e; });
    this.keep.set({ ...this.me, name, car });
  }
  async logIn(email, password) {
    const t = await this.id("signInWithPassword", { email, password, returnSecureToken: true });
    this.keep.set(null); this.keepLogin(t, { email: t.email });
    await this.look();
    const p = await this.docs(`/players/${this.uid}`).then((d) => plain(d.fields), (e) => { if (e.status === 404) return null; throw e; });
    if (p) this.keep.set({ ...this.me, name: p.name, car: p.car });
  }
  /** Whether the email is confirmed by now. */
  async look() { const u = (await this.id("lookup", { idToken: await this.signedIn() })).users?.[0]; if (u) this.keep.set({ ...this.me, email: u.email, verified: !!u.emailVerified }); }
  async sendCheck() { await this.id("sendOobCode", { requestType: "VERIFY_EMAIL", idToken: await this.signedIn() }); }
  /** Says nothing about whether the email has an account. */
  async forgot(email) { await this.id("sendOobCode", { requestType: "PASSWORD_RESET", email }).catch((e) => { if (e.code !== "EMAIL_NOT_FOUND") throw e; }); }
  /** Anybody can hold an unlocked phone, so what matters asks for the password again. */
  async prove(password) { this.keepLogin(await this.id("signInWithPassword", { email: this.me.email, password, returnSecureToken: true })); return this.token.id; }
  /** Firebase logs all other phones and browsers out. */
  async changePassword(old, password) {
    if (await leaked(password)) throw Object.assign(new Error("leaked"), { code: "LEAKED" });
    this.keepLogin(await this.id("update", { idToken: await this.prove(old), password, returnSecureToken: true }));
  }
  /** The email only changes when the link in the new mailbox is opened. */
  async changeEmail(password, email) { await this.id("sendOobCode", { requestType: "VERIFY_AND_CHANGE_EMAIL", idToken: await this.prove(password), newEmail: email }); }
  logOut() { this.keep.set(null); this.token = null; }
  /** Everything on the server, then the account itself. */
  async deleteAccount(password) {
    await this.prove(password);
    const [friends, requests, devices] = await Promise.all(["friends", "requests", "devices"].map((box) => this.list(box))), own = (box) => (d) => ({ delete: this.name(`players/${this.uid}/${box}/${last(d)}`) });
    await this.dropCar().catch((e) => { if (e.status !== 403) throw e; });
    await this.commit(...friends.flatMap((d) => [own("friends")(d), { delete: this.name(`players/${last(d)}/friends/${this.uid}`) }]), ...requests.map(own("requests")), ...devices.map(own("devices")),
      ...(this.me.name ? [{ delete: this.name(`usernames/${this.me.name}`) }, { delete: this.name(`players/${this.uid}`) }] : []));
    await this.id("delete", { idToken: this.token.id });
    this.logOut();
  }

  // ----- Friends
  /** Sends what this device counted and returns the sum of all devices. */
  async publish(now) {
    await this.commit({ update: { name: this.name(`players/${this.uid}/devices/${this.device}`), ...wrap(now) } });
    const sum = total((await this.list("devices")).map((d) => plain(d.fields)), now.month), { name, car } = this.me;
    await this.commit({ update: { name: this.name(`players/${this.uid}`), ...wrap({ name, car, ...sum }) } });
    return sum;
  }
  /** Returns "self", "unknown" or "sent". */
  async invite(name) {
    if (nameTrouble(name)) return "unknown";
    const owner = await this.docs(`/usernames/${name}`).catch((e) => { if (e.status === 404) return null; throw e; });
    if (!owner) return "unknown";
    const uid = plain(owner.fields).uid;
    if (uid === this.uid) return "self";
    await this.commit({ update: { name: this.name(`players/${uid}/requests/${this.uid}`), ...wrap({ name: this.me.name }) } });
    return "sent";
  }
  accept(uid) {
    return this.commit({ update: { name: this.name(`players/${this.uid}/friends/${uid}`), fields: {} } }, { update: { name: this.name(`players/${uid}/friends/${this.uid}`), fields: {} } }, { delete: this.name(`players/${this.uid}/requests/${uid}`) });
  }
  decline(uid) { return this.commit({ delete: this.name(`players/${this.uid}/requests/${uid}`) }); }
  remove(uid) { return this.commit({ delete: this.name(`players/${this.uid}/friends/${uid}`) }, { delete: this.name(`players/${uid}/friends/${this.uid}`) }); }
  // ----- Where the car is. One record, always the last place, never the way there.
  sendCar(car) { return this.commit({ update: { name: this.name(`players/${this.uid}/live/now`), ...wrap(car) } }); }
  dropCar() { return this.commit({ delete: this.name(`players/${this.uid}/live/now`) }); }
  /** Null: shares nothing, or is no friend any more. */
  readCar(uid) { return this.docs(`/players/${uid}/live/now`).then((d) => plain(d.fields), (e) => { if (e.status === 403 || e.status === 404) return null; throw e; }); }
  async load() {
    await this.signedIn();
    const [friends, requests] = await Promise.all([this.list("friends"), this.list("requests")]);
    // Somebody who left is still in the list, but can not be read any more.
    const players = await Promise.all(friends.map((d) => this.docs(`/players/${last(d)}`).then((p) => ({ uid: last(p), ...plain(p.fields) }), (e) => { if (e.status === 403 || e.status === 404) return null; throw e; })));
    return { players: players.filter(Boolean), requests: requests.map((d) => ({ uid: last(d), ...plain(d.fields) })) };
  }
}

/** What went wrong, in words. Never says whether it was the email or the password. */
export function explain(e) {
  const text = { offline: "No connection. Try again", NAME_TAKEN: "This username is taken", BAD_NAME: "This username does not work", LEAKED: "This password is in a known data leak. Pick another one",
    EMAIL_EXISTS: "This email has an account already. Log in, or reset the password", INVALID_EMAIL: "This is not an email address", INVALID_NEW_EMAIL: "This is not an email address", MISSING_PASSWORD: "Type your password",
    INVALID_LOGIN_CREDENTIALS: "Email or password is wrong", INVALID_PASSWORD: "Email or password is wrong", EMAIL_NOT_FOUND: "Email or password is wrong", USER_DISABLED: "This account is turned off",
    TOO_MANY_ATTEMPTS_TRY_LATER: "Too many tries. Wait a few minutes", QUOTA_EXCEEDED: "Too many mails today. Try again tomorrow", RESOURCE_EXHAUSTED: "Too many requests today. Try again tomorrow",
    PASSWORD_DOES_NOT_MEET_REQUIREMENTS: "This password is too short or too long", WEAK_PASSWORD: "This password is too short", LOGGED_OUT: "You were logged out. Log in again" }[e.code];
  return text ?? "The server did not accept that";
}
