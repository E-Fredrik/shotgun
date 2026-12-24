// The open map in the colours of a calm car map: pale land, white streets, warm highways. One recipe for day and night.
const DAY = { land: "#f7f5f1", green: "#c0e8a3", water: "#9ad7f3", building: "#e4e2df", edge: "#ffffff", minor: "#c9cdd0", major: "#a9afb3", majorEdge: "#ffffff", motor: "#fbd67f", motorEdge: "#e6b24c", path: "#e4e1da", rail: "#d2cec5", text: "#4a4a4d", halo: "#ffffff", waterText: "#3f86a8", special: "#f3ece6" };
const NIGHT = { land: "#23262d", green: "#26382f", water: "#17364a", building: "#2b2f37", edge: "#1b1d23", minor: "#3a3f4a", major: "#4b515f", majorEdge: "#1b1d23", motor: "#7a6a3d", motorEdge: "#1b1d23", path: "#30343d", rail: "#3a3e47", text: "#c9ccd4", halo: "#1b1d23", waterText: "#7fb4cf", special: "#292a33" };

let base;
export async function mapStyle(night) {
  base ??= fetch("https://tiles.openfreemap.org/styles/liberty", { signal: AbortSignal.timeout(12000) }).then((r) => r.json()).catch((e) => { base = null; throw e; });
  const style = structuredClone(await base), c = night ? NIGHT : DAY;
  style.layers = style.layers.filter((l) => !["natural_earth", "building", "landuse_residential", "park_outline", "landcover_wetland", "road_area_pattern"].includes(l.id));
  for (const l of style.layers) {
    const p = (l.paint ??= {});
    if (l.type === "background") p["background-color"] = c.land;
    if (l.type === "fill") { p["fill-color"] = fill(l.id, c); delete p["fill-outline-color"]; }
    if (l.type === "fill-extrusion") { p["fill-extrusion-color"] = c.building; p["fill-extrusion-opacity"] = 1; }
    if (l.type === "line") p["line-color"] = stroke(l.id, c);
    if (l.type === "symbol") {
      const water = l.id.startsWith("water");
      p["text-color"] = water ? c.waterText : c.text;
      p["text-halo-color"] = c.halo; p["text-halo-width"] = 1.4;
      if (JSON.stringify(l.layout?.["text-font"] ?? "").includes("Italic")) l.layout["text-font"] = ["Noto Sans Regular"];
    }
  }
  return style;
}
function fill(id, c) {
  if (id === "water") return c.water;
  if (/park|wood|grass|pitch|track|cemetery/.test(id)) return c.green;
  return c.special;
}
function stroke(id, c) {
  const edge = id.endsWith("casing");
  if (id.startsWith("waterway")) return c.water;
  if (id.includes("rail")) return c.rail;
  if (id.startsWith("boundary")) return c.rail;
  if (id.includes("motorway")) return edge ? c.motorEdge : c.motor;
  if (/trunk|secondary|link/.test(id)) return edge ? c.majorEdge : c.major;
  if (id.includes("path")) return c.path;
  return edge ? c.edge : c.minor;
}
