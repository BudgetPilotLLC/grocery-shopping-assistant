// Candidate indices refer to the client's matched offers for each line.
// Prices are caller-provided estimates, never authoritative checkout quotes.
const units = new Map(Object.entries({
  oz: ["weight", 1], lb: ["weight", 16], g: ["weight", 0.03527396195],
  kg: ["weight", 35.27396195], fl_oz: ["volume", 1], cup: ["volume", 8],
  pt: ["volume", 16], qt: ["volume", 32], gal: ["volume", 128],
  ct: ["count", 1], item: ["count", 1], dozen: ["count", 12],
  pack: ["pack", 1], bag: ["bag", 1], box: ["box", 1], bunch: ["bunch", 1],
  can: ["can", 1], jar: ["jar", 1], loaf: ["loaf", 1],
}));
const positive = n => Number.isFinite(n) && n > 0 && n <= 100000;
const label = s => typeof s === "string" && s.length <= 80 && s.trim() === s && s.length > 0;

function packages(line, offer) {
  if (line.servingsRequested != null)
    return positive(offer.servings) ? Math.ceil(line.servingsRequested / offer.servings) : null;
  const [kind, factor] = units.get(line.unit);
  const size = units.get(offer.sizeUnit);
  if (size && kind === size[0] && positive(offer.sizeQuantity)) {
    const ratio = line.quantity * factor / (offer.sizeQuantity * size[1]);
    return Math.max(1, Math.ceil(ratio - Number.EPSILON * ratio * 4));
  }
  // A bare shopping-list entry requests whole packages, not a weight.
  return line.unit === "item" ? Math.ceil(line.quantity) : null;
}

export function compare(input) {
  const { stores, lines, zip, demo } = input ?? {};
  if (!Array.isArray(stores) || !stores.length || stores.length > 20 ||
      !stores.every(label) || new Set(stores).size !== stores.length ||
      typeof demo !== "boolean" || typeof zip !== "string" || zip.length > 12 ||
      (!demo && !/^\d{5}$/.test(zip)) ||
      !Array.isArray(lines) || !lines.length || lines.length > 150)
    throw new TypeError("Invalid basket");

  const plans = stores.map(store => ({ store, cents: 0, missing: [] }));
  let splitCents = 0;
  const results = lines.map((line, index) => {
    if (!positive(line?.quantity) || !units.has(line.unit) ||
        (line.servingsRequested != null && !positive(line.servingsRequested)) ||
        !Array.isArray(line.offers) || line.offers.length > 100)
      throw new TypeError("Invalid line");
    const matches = [];
    line.offers.forEach((offer, candidate) => {
      if (!offer || !stores.includes(offer.store) || offer.sample !== demo ||
          (!demo && offer.zip !== zip) || !positive(offer.price)) return;
      const count = packages(line, offer);
      const cents = Math.round(offer.price * 100);
      if (!count || count > 100000 || !cents || Math.abs(offer.price * 100 - cents) > 1e-6) return;
      matches.push({ candidate, count, cents: cents * count });
    });
    matches.sort((a, b) => a.cents - b.cents);
    for (const plan of plans) {
      const best = matches.find(m => line.offers[m.candidate].store === plan.store);
      if (best) plan.cents += best.cents;
      else plan.missing.push(index);
    }
    splitCents += matches[0]?.cents ?? 0;
    return matches;
  });
  plans.sort((a, b) => a.missing.length - b.missing.length || a.cents - b.cents);
  const cheapest = plans.find(plan => !plan.missing.length) ?? null;
  // Prefer a single trip when splitting would save nothing.
  if (cheapest && cheapest.cents === splitCents) {
    results.forEach((matches, i) => {
      const at = matches.findIndex(m => lines[i].offers[m.candidate].store === cheapest.store);
      matches.unshift(...matches.splice(at, 1));
    });
  }
  return {
    demo, currency: "USD", source: "client_estimate", results, plans, cheapest,
    matchedCount: results.filter(row => row.length).length, splitCents,
    savingsCents: cheapest ? cheapest.cents - splitCents : null,
  };
}
