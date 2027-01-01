// Works out where the goods of an inward trip are now, so their freight can
// follow them. Goods count as still in a godown while it holds enough of that
// item; only the shortfall is traced through later transfers out of it.

const roundQty = (v) => Math.round((Number(v) || 0) * 1000) / 1000;
const roundMoney = (v) => Math.round((Number(v) || 0) * 100) / 100;
const keyOf = (godownId, product) => `${godownId}|${product}`;

/** Splits the trip charge over the lines by goods value; paise go to the largest. */
function splitCharge(entries, totalCharge) {
  const total = entries.reduce((sum, e) => sum + e.netCost, 0);
  if (!entries.length || total <= 0) return entries.map(() => 0);
  let largest = 0;
  entries.forEach((e, i) => { if (e.netCost > entries[largest].netCost) largest = i; });
  let used = 0;
  const shares = entries.map((e, i) => {
    if (i === largest) return 0;
    const share = roundMoney((totalCharge * e.netCost) / total);
    used = roundMoney(used + share);
    return share;
  });
  shares[largest] = Math.max(0, roundMoney(totalCharge - used));
  return shares;
}

/**
 * entries: [{ godownId, product, qty, netCost, since }]
 * stock:   [{ godownId, product, qty, value }]
 * moves:   [{ id, fromGodownId, toGodownId, product, qty, createdAt, number }]
 */
function planTripFreight({ entries, totalCharge, stock, moves }) {
  const stockMap = new Map(stock.map((s) => [keyOf(s.godownId, s.product), s]));
  const ordered = [...moves].sort((a, b) => a.createdAt - b.createdAt || a.id - b.id);
  const claimed = new Map();
  const traced = new Map();

  const find = (godownId, product, qty, since, via, depth, found) => {
    const key = keyOf(godownId, product);
    const free = roundQty(Number(stockMap.get(key)?.qty || 0) - (claimed.get(key) || 0));
    const here = roundQty(Math.max(0, Math.min(qty, free)));
    if (here > 0) {
      claimed.set(key, roundQty((claimed.get(key) || 0) + here));
      found.push({ godownId, qty: here, via });
    }
    let left = roundQty(qty - here);
    if (depth >= 5) return left;
    for (const move of ordered) {
      if (left <= 0) break;
      if (move.fromGodownId !== godownId || move.product !== product || move.createdAt < since) continue;
      const take = roundQty(Math.min(left, move.qty - (traced.get(move.id) || 0)));
      if (take <= 0) continue;
      traced.set(move.id, roundQty((traced.get(move.id) || 0) + take));
      const lost = find(move.toGodownId, product, take, move.createdAt, move.number, depth + 1, found);
      left = roundQty(left - (take - lost));
    }
    return left;
  };

  const shares = splitCharge(entries, totalCharge);
  return entries.map((entry, i) => {
    const share = shares[i];
    const found = [];
    const notAddedQty = entry.qty > 0
      ? find(entry.godownId, entry.product, entry.qty, entry.since, null, 0, found)
      : 0;
    const foundQty = roundQty(found.reduce((sum, p) => sum + p.qty, 0));
    const placed = foundQty > 0 ? roundMoney(share * Math.min(1, foundQty / entry.qty)) : 0;
    let used = 0;
    const parts = found.map((p, n) => {
      const added = n === found.length - 1
        ? roundMoney(placed - used)
        : roundMoney((share * p.qty) / entry.qty);
      used = roundMoney(used + added);
      return { ...p, added };
    });
    return { share, parts, notAddedQty, notAdded: roundMoney(share - placed) };
  });
}

module.exports = { planTripFreight, splitCharge, roundMoney };
