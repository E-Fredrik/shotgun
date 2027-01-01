// How hard a password is to guess, and whether it is in a known leak. The first part is pure and mirrors Password.swift: change both.
export const LEAST = 10, MOST = 128;
const COMMON = ["password", "passwort", "katasandi", "rahasia", "sayang", "bismillah", "indonesia", "surabaya", "jakarta", "qwerty", "qwertz", "asdfgh", "zxcvbn", "letmein", "welcome", "iloveyou", "monkey", "dragon", "football", "sunshine", "princess", "admin", "login", "master", "superman", "shotgun", "triprank", "abc123"];
const LOOKS = { "@": "a", 4: "a", 3: "e", 1: "i", "!": "i", 0: "o", $: "s", 5: "s", 7: "t" };

/** level: 0 empty, 1 weak, 2 fair, 3 good, 4 strong. personal: the username and the email, which others know. */
export function strength(password, personal = []) {
  const chars = [...password];
  if (!chars.length) return { level: 0, label: "", hint: `At least ${LEAST} characters. A few unusual words work well.` };
  const lower = chars.map((c) => c.toLowerCase()), soft = lower.map((c) => LOOKS[c] ?? c), easy = chars.map(() => false);
  // A known word is one guess, not eight letters.
  const words = [...COMMON, ...personal.flatMap((p) => [p, p.split("@")[0]]).map((p) => p.toLowerCase())].filter((w) => w.length >= 3);
  for (const word of new Set(words)) for (const text of [lower, soft]) {
    const w = [...word];
    for (let i = 0; i + w.length <= text.length; i++) if (w.every((c, k) => text[i + k] === c)) for (let k = 1; k < w.length; k++) easy[i + k] = true;
  }
  // So is a year.
  for (let i = 0; i + 4 <= chars.length; i++) if (/^(19|20)\d\d$/.test(lower.slice(i, i + 4).join(""))) for (let k = 1; k < 4; k++) easy[i + k] = true;
  // 1234, aaaa and dcba go on by themselves.
  const step = (i) => lower[i].codePointAt(0) - lower[i - 1].codePointAt(0);
  for (let i = 2; i < chars.length; i++) if (Math.abs(step(i)) <= 1 && step(i) === step(i - 1)) easy[i] = true;
  // The same piece again and again is one piece.
  for (let n = 1; n <= chars.length / 2; n++) if (chars.length % n === 0 && lower.every((c, i) => c === lower[i % n])) { for (let i = n; i < chars.length; i++) easy[i] = true; break; }
  const pool = (/[a-z]/.test(password) ? 26 : 0) + (/[A-Z]/.test(password) ? 26 : 0) + (/[0-9]/.test(password) ? 10 : 0) + (/[^A-Za-z0-9]/.test(password) ? 33 : 0);
  const bits = easy.filter((e) => !e).length * Math.log2(Math.max(2, pool));
  if (chars.length < LEAST) return { level: 1, label: "Too short", hint: `${LEAST - chars.length} more ${LEAST - chars.length === 1 ? "character" : "characters"}` };
  if (chars.length > MOST) return { level: 1, label: "Too long", hint: `At most ${MOST} characters` };
  if (bits < 40) return { level: 1, label: "Weak", hint: "Easy to guess. Add a few unusual words" };
  if (bits < 55) return { level: 2, label: "Fair", hint: "Good enough. Longer is better" };
  return bits < 75 ? { level: 3, label: "Good", hint: "" } : { level: 4, label: "Strong", hint: "" };
}
export const allowed = (password, personal) => strength(password, personal).level >= 2;

const RESERVED = ["admin", "administrator", "moderator", "support", "shotgun", "triprank", "official", "system", "root", "null", "undefined", "you"];
export const tidyName = (text) => text.trim().replace(/^@/, "").toLowerCase();
/** What is wrong with a username, or null. */
export function nameTrouble(name) {
  if (name.length < 3) return "At least 3 characters";
  if (name.length > 20) return "At most 20 characters";
  if (!/^[a-z]/.test(name)) return "Start with a letter";
  if (!/^[a-z0-9_]+$/.test(name)) return "Only letters a to z, numbers and _";
  return RESERVED.includes(name) ? "This name is reserved" : null;
}
export const isEmail = (text) => /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(text) && text.length <= 254;

/** Asks Have I Been Pwned with the first 5 of 40 letters of a fingerprint, so it never learns the password. No answer counts as no leak. */
export async function leaked(password, fetcher = fetch) {
  const hash = [...new Uint8Array(await crypto.subtle.digest("SHA-1", new TextEncoder().encode(password)))].map((b) => b.toString(16).padStart(2, "0")).join("").toUpperCase();
  const text = await fetcher(`https://api.pwnedpasswords.com/range/${hash.slice(0, 5)}`, { signal: AbortSignal.timeout(6000), referrerPolicy: "no-referrer" }).then((r) => (r.ok ? r.text() : "")).catch(() => "");
  return text.split(/\r?\n/).some((row) => { const [end, n] = row.split(":"); return end === hash.slice(5) && Number(n) > 0; });
}
