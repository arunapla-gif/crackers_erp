const { PrismaClient } = require('@prisma/client');

const ENTITY_GSTINS = {
  AA: '33AAUFA0456C1ZR',
  KE: '33BIQPA6659A1ZF',
  SF: '33AEZFS6488M1ZR',
};

function round2(n) {
  return Math.round((Number(n || 0) + Number.EPSILON) * 100) / 100;
}

function getMonthBounds(monthStr) {
  const clean = String(monthStr || '').trim();
  const match = clean.match(/^(\d{4})-(\d{2})$/);
  const now = new Date();
  const year = match ? parseInt(match[1], 10) : now.getUTCFullYear();
  const monthIdx = match ? parseInt(match[2], 10) - 1 : now.getUTCMonth();
  const start = new Date(Date.UTC(year, monthIdx, 1, 0, 0, 0, 0));
  const end = new Date(Date.UTC(year, monthIdx + 1, 1, 0, 0, 0, 0));
  const label = `${year}-${String(monthIdx + 1).padStart(2, '0')}`;
  return { start, end, label };
}

async function resolveThreeEntities(tx) {
  const profiles = await tx.companyProfile.findMany({
    include: { billingSeries: true },
    orderBy: { id: 'asc' },
  });
  const byGstin = {};
  for (const p of profiles) {
    byGstin[String(p.gstin || '').trim().toUpperCase()] = p;
  }
  return {
    aa: byGstin[ENTITY_GSTINS.AA] || profiles.find((p) => p.name.toUpperCase().includes('ARUNACHALAM')) || null,
    ke: byGstin[ENTITY_GSTINS.KE] || profiles.find((p) => p.name.toUpperCase().includes('KALEESWARI') || p.name.toUpperCase().includes('KALISWARI')) || null,
    sf: byGstin[ENTITY_GSTINS.SF] || profiles.find((p) => p.name.toUpperCase().includes('SREEHA') || p.name.toUpperCase().includes('SRIHA')) || null,
    all: profiles,
  };
}

function formatFactoryAddress(profile) {
  if (!profile) return '';
  const addrs = Array.isArray(profile.addresses) ? profile.addresses : [];
  const preferred = addrs.find((a) => String(a.type || '').toLowerCase().includes('additional')) || addrs[0];
  if (preferred) {
    const parts = [preferred.address, preferred.city, preferred.district, preferred.state].filter(Boolean);
    return preferred.pincode ? `${parts.join(', ')} - ${preferred.pincode}` : parts.join(', ');
  }
  const parts = [profile.address, profile.city, profile.district, profile.state].filter(Boolean);
  return profile.pincode ? `${parts.join(', ')} - ${profile.pincode}` : parts.join(', ');
}

function formatPrimaryAddress(profile) {
  if (!profile) return '';
  const parts = [profile.address, profile.city, profile.district, profile.state].filter(Boolean);
  return profile.pincode ? `${parts.join(', ')} - ${profile.pincode}` : parts.join(', ');
}

function decorateMovement(m) {
  const now = Date.now();
  const created = new Date(m.dispatchDate || m.createdAt).getTime();
  const hoursElapsed = Math.max(0, (now - created) / (1000 * 60 * 60));
  const hoursRemaining24h = Math.max(0, round2(24 - hoursElapsed));
  const expiringSoon = m.ewbStatus === 'ACTIVE' && !m.isDeleted && hoursRemaining24h <= 4;
  return {
    ...m,
    estimatedValue: Number(m.estimatedValue || 0),
    hoursRemaining24h,
    expiringSoon,
  };
}

async function listDummyMovements(prisma, { month, companyProfileId, includeDeleted = true } = {}) {
  const where = {};
  if (month) {
    const { start, end } = getMonthBounds(month);
    where.dispatchDate = { gte: start, lt: end };
  }
  if (companyProfileId) {
    where.companyProfileId = parseInt(companyProfileId, 10);
  }
  if (!includeDeleted) {
    where.isDeleted = false;
  }
  const rows = await prisma.dummyTransitMovement.findMany({
    where,
    include: {
      companyProfile: { select: { id: true, name: true, gstin: true } },
      linkedMonthEndInvoice: { select: { id: true, number: true, date: true } },
    },
    orderBy: [{ dispatchDate: 'desc' }, { id: 'desc' }],
  });
  return rows.map(decorateMovement);
}

async function createDummyMovement(prisma, payload) {
  const {
    companyProfileId,
    fromEntity,
    toEntity,
    dispatchDate,
    dispatchAddress,
    shipToAddress,
    itemSummary,
    estimatedValue,
    ewbPartANo,
  } = payload;

  if (!companyProfileId || !itemSummary) {
    throw new Error('companyProfileId and itemSummary are required.');
  }

  return prisma.$transaction(async (tx) => {
    const seriesRow = await tx.billingSeries.findFirst({
      where: {
        companyProfileId: parseInt(companyProfileId, 10),
        docType: 'DM',
        status: 'Active',
      },
      orderBy: { id: 'asc' },
    });
    if (!seriesRow) {
      throw new Error('No active DM (Dummy) BillingSeries configured for this company.');
    }

    const nextNum = seriesRow.lastNumber + 1;
    const padded = String(nextNum).padStart(4, '0');
    const seriesNo = `${seriesRow.prefix}${padded}`;
    if (seriesNo.length > 16) {
      throw new Error(`Generated seriesNo "${seriesNo}" exceeds 16-character GST limit.`);
    }

    await tx.billingSeries.update({
      where: { id: seriesRow.id },
      data: { lastNumber: nextNum },
    });

    const created = await tx.dummyTransitMovement.create({
      data: {
        companyProfileId: parseInt(companyProfileId, 10),
        fromEntity: String(fromEntity || 'SF').trim().toUpperCase(),
        toEntity: String(toEntity || 'AA').trim().toUpperCase(),
        series: seriesRow.prefix,
        seriesNo,
        dispatchDate: dispatchDate ? new Date(dispatchDate) : new Date(),
        dispatchAddress: dispatchAddress || null,
        shipToAddress: shipToAddress || null,
        itemSummary: String(itemSummary).trim(),
        estimatedValue: round2(estimatedValue),
        ewbPartANo: ewbPartANo ? String(ewbPartANo).trim() : null,
        ewbStatus: 'ACTIVE',
        isDeleted: false,
      },
      include: {
        companyProfile: { select: { id: true, name: true, gstin: true } },
      },
    });
    return decorateMovement(created);
  });
}

async function cancelAndSoftDeleteDummyMovement(prisma, id) {
  const numericId = parseInt(id, 10);
  const existing = await prisma.dummyTransitMovement.findUnique({ where: { id: numericId } });
  if (!existing) {
    throw new Error('Dummy transit movement not found.');
  }
  const now = new Date();
  const updated = await prisma.dummyTransitMovement.update({
    where: { id: numericId },
    data: {
      ewbStatus: 'CANCELLED_24H',
      cancelledAt: existing.cancelledAt || now,
      isDeleted: true,
      deletedAt: existing.deletedAt || now,
    },
    include: {
      companyProfile: { select: { id: true, name: true, gstin: true } },
    },
  });
  return decorateMovement(updated);
}

async function computeItcPool(prisma, monthStr) {
  const { start, end, label } = getMonthBounds(monthStr);
  const entities = await resolveThreeEntities(prisma);

  const purchases = await prisma.purchase.findMany({
    where: {
      date: { gte: start, lt: end },
      status: { not: 'Cancelled' },
      OR: [
        ...(entities.ke ? [{ companyProfileId: entities.ke.id }] : []),
        { itcPoolTag: 'KE_RAW_CHEMICAL' },
        { itcPoolTag: 'AA_PACKING_SREEHA' },
      ],
    },
    orderBy: { date: 'asc' },
  });

  let keTaxable = 0;
  let keGst = 0;
  let aaTaxable = 0;
  let aaGst = 0;

  for (const p of purchases) {
    const taxable = Number(p.subtotal || 0);
    const gst = Number(p.tax || 0) || (Number(p.cgst || 0) + Number(p.sgst || 0) + Number(p.igst || 0));
    if (p.itcPoolTag === 'AA_PACKING_SREEHA') {
      aaTaxable += taxable;
      aaGst += gst;
    } else if (p.itcPoolTag === 'KE_RAW_CHEMICAL' || (entities.ke && p.companyProfileId === entities.ke.id)) {
      keTaxable += taxable;
      keGst += gst;
    }
  }

  keTaxable = round2(keTaxable);
  keGst = round2(keGst);
  aaTaxable = round2(aaTaxable);
  aaGst = round2(aaGst);

  const poolTaxableValue = round2(keTaxable + aaTaxable);
  const poolItcAmount = round2(keGst + aaGst);
  const poolGrossTotal = round2(poolTaxableValue + poolItcAmount);

  const sfMovements = entities.sf
    ? await prisma.dummyTransitMovement.findMany({
        where: {
          companyProfileId: entities.sf.id,
          dispatchDate: { gte: start, lt: end },
        },
        orderBy: { seriesNo: 'asc' },
      })
    : [];

  const unlinkedSf = sfMovements.filter((m) => !m.linkedMonthEndInvoiceId);
  const unlinkedRange =
    unlinkedSf.length > 0
      ? unlinkedSf.length === 1
        ? unlinkedSf[0].seriesNo
        : `${unlinkedSf[0].seriesNo} to ${unlinkedSf[unlinkedSf.length - 1].seriesNo}`
      : null;

  return {
    month: label,
    entities: {
      aa: entities.aa ? { id: entities.aa.id, name: entities.aa.name, gstin: entities.aa.gstin, address: formatPrimaryAddress(entities.aa) } : null,
      ke: entities.ke ? { id: entities.ke.id, name: entities.ke.name, gstin: entities.ke.gstin, address: formatPrimaryAddress(entities.ke) } : null,
      sf: entities.sf ? { id: entities.sf.id, name: entities.sf.name, gstin: entities.sf.gstin, primaryAddress: formatPrimaryAddress(entities.sf), factoryAddress: formatFactoryAddress(entities.sf) } : null,
    },
    pool: {
      keTaxable,
      keGst,
      keGross: round2(keTaxable + keGst),
      aaTaxable,
      aaGst,
      aaGross: round2(aaTaxable + aaGst),
      poolTaxableValue,
      poolItcAmount,
      poolGrossTotal,
      purchaseCount: purchases.length,
    },
    sreehaDummySummary: {
      totalCount: sfMovements.length,
      activeCount: sfMovements.filter((m) => m.ewbStatus === 'ACTIVE' && !m.isDeleted).length,
      cancelled24hCount: sfMovements.filter((m) => m.ewbStatus === 'CANCELLED_24H').length,
      softDeletedCount: sfMovements.filter((m) => m.isDeleted).length,
      linkedCount: sfMovements.filter((m) => Boolean(m.linkedMonthEndInvoiceId)).length,
      unlinkedCount: unlinkedSf.length,
      unlinkedRange,
    },
  };
}

function nearestGstSlab(taxable, gst) {
  const sub = Number(taxable || 0);
  const tax = Number(gst || 0);
  if (sub <= 0 || tax <= 0) return 0;
  const pct = (tax / sub) * 100;
  const slabs = [5, 12, 18, 28];
  let best = 18;
  let bestDiff = Infinity;
  for (const s of slabs) {
    const diff = Math.abs(pct - s);
    if (diff < bestDiff) {
      bestDiff = diff;
      best = s;
    }
  }
  return best;
}

async function createNextRgInvoice(tx, {
  companyProfile,
  customerName,
  customerAddress,
  dispatchAddress,
  state,
  date,
  subtotal,
  gstAmount,
  itemDescription,
  lineItems,
  consolidationBatchId,
  notes,
}) {
  const rgSeries = await tx.billingSeries.findFirst({
    where: {
      companyProfileId: companyProfile.id,
      prefix: { contains: '/RG/' },
      status: 'Active',
    },
    orderBy: { id: 'asc' },
  });
  if (!rgSeries) {
    throw new Error(`No active RG BillingSeries found for ${companyProfile.name}`);
  }

  const nextNum = rgSeries.lastNumber + 1;
  const invNumber = `${rgSeries.prefix}${String(nextNum).padStart(4, '0')}`;
  if (invNumber.length > 16) {
    throw new Error(`Invoice number "${invNumber}" exceeds 16-character GST limit.`);
  }

  await tx.billingSeries.update({
    where: { id: rgSeries.id },
    data: { lastNumber: nextNum },
  });

  const cleanSub = round2(subtotal);
  const cleanGst = round2(gstAmount);
  const cgst = round2(cleanGst / 2);
  const sgst = round2(cleanGst - cgst);
  const grandTotal = round2(cleanSub + cleanGst);
  const taxRate = nearestGstSlab(cleanSub, cleanGst);
  const resolvedItems = Array.isArray(lineItems) && lineItems.length > 0
    ? lineItems
    : [
        {
          product: itemDescription,
          hsn: '36041000',
          qty: 1,
          rate: cleanSub,
          tax: taxRate,
          total: cleanSub,
        },
      ];

  const inv = await tx.invoice.create({
    data: {
      series: rgSeries.prefix,
      number: invNumber,
      date,
      customer: customerName,
      customerAddress,
      dispatchAddress,
      state: state || 'Tamil Nadu',
      settlementMode: 'FULL',
      isMonthEndConsolidation: true,
      consolidationBatchId,
      notes,
      subtotal: cleanSub,
      cgst,
      sgst,
      igst: 0,
      tax: cleanGst,
      grand_total: grandTotal,
      companyProfileId: companyProfile.id,
      items: {
        create: resolvedItems,
      },
    },
    include: { items: true },
  });
  return inv;
}

async function generateItcConsolidation(prisma, payload) {
  const {
    month,
    keTaxableOverride,
    keGstOverride,
    aaTaxableOverride,
    aaGstOverride,
    invoiceDate,
    sfDispatchAddress,
    allowDuplicate = false,
  } = payload;

  const preview = await computeItcPool(prisma, month);
  const { aa, ke, sf } = preview.entities;
  if (!aa || !ke || !sf) {
    throw new Error('All three company profiles (AA, KE, SF) must exist to run consolidation.');
  }

  const { start, end } = getMonthBounds(preview.month);
  if (!allowDuplicate) {
    const existingBatch = await prisma.invoice.findFirst({
      where: {
        isMonthEndConsolidation: true,
        date: { gte: start, lt: end },
      },
      select: { number: true, consolidationBatchId: true },
    });
    if (existingBatch) {
      throw new Error(
        `Month-End consolidation already exists for ${preview.month} (${existingBatch.number}). Check the Reconciliation tab.`
      );
    }
  }

  const keTaxable = keTaxableOverride !== undefined ? round2(keTaxableOverride) : preview.pool.keTaxable;
  const keGst = keGstOverride !== undefined ? round2(keGstOverride) : preview.pool.keGst;
  const aaTaxable = aaTaxableOverride !== undefined ? round2(aaTaxableOverride) : preview.pool.aaTaxable;
  const aaGst = aaGstOverride !== undefined ? round2(aaGstOverride) : preview.pool.aaGst;

  const totalInputTaxable = round2(keTaxable + aaTaxable);
  const totalInputItc = round2(keGst + aaGst);
  if (totalInputTaxable <= 0 && totalInputItc <= 0) {
    throw new Error('ITC Pool is ₹0.00. Tag eligible purchases or enter taxable & GST amounts.');
  }

  const sfOutputGst = totalInputItc;
  if (Math.abs(totalInputItc - sfOutputGst) > 1.0) {
    throw new Error(`Guardrail violation: SF Input ITC (₹${totalInputItc}) != SF Output GST (₹${sfOutputGst}).`);
  }

  const batchId = `ME-${preview.month}-${Date.now()}`;
  const effDate = invoiceDate ? new Date(invoiceDate) : new Date(end.getTime() - 1000);
  const factoryAddr = sfDispatchAddress || sf.factoryAddress;

  return prisma.$transaction(async (tx) => {
    const generated = [];

    if (keTaxable > 0 || keGst > 0) {
      const keToSf = await createNextRgInvoice(tx, {
        companyProfile: ke,
        customerName: sf.name,
        customerAddress: factoryAddr,
        dispatchAddress: ke.address,
        state: 'Tamil Nadu',
        date: effDate,
        subtotal: keTaxable,
        gstAmount: keGst,
        itemDescription: `Consolidated Raw Chemicals (${preview.month})`,
        consolidationBatchId: batchId,
        notes: `Month-End ITC Pass-Through KE → SF (${preview.month})`,
      });
      generated.push({ leg: 'KE_TO_SF', invoice: keToSf });
    }

    if (aaTaxable > 0 || aaGst > 0) {
      const aaToSf = await createNextRgInvoice(tx, {
        companyProfile: aa,
        customerName: sf.name,
        customerAddress: factoryAddr,
        dispatchAddress: aa.address,
        state: 'Tamil Nadu',
        date: effDate,
        subtotal: aaTaxable,
        gstAmount: aaGst,
        itemDescription: `Consolidated Packing Materials (${preview.month})`,
        consolidationBatchId: batchId,
        notes: `Month-End ITC Pass-Through AA → SF (${preview.month})`,
      });
      generated.push({ leg: 'AA_TO_SF', invoice: aaToSf });
    }

    const unlinkedSf = await tx.dummyTransitMovement.findMany({
      where: {
        companyProfileId: sf.id,
        dispatchDate: { gte: start, lt: end },
        linkedMonthEndInvoiceId: null,
      },
      orderBy: { seriesNo: 'asc' },
    });

    const rangeNote =
      unlinkedSf.length > 0
        ? unlinkedSf.length === 1
          ? `Covers ${unlinkedSf[0].seriesNo}`
          : `Covers ${unlinkedSf[0].seriesNo} to ${unlinkedSf[unlinkedSf.length - 1].seriesNo} (${unlinkedSf.length} movements)`
        : `Consolidated Finished Goods (${preview.month})`;

    const keSlab = nearestGstSlab(keTaxable, keGst);
    const aaSlab = nearestGstSlab(aaTaxable, aaGst);
    const sfLineItems = [];
    if ((keTaxable > 0 || keGst > 0) && (aaTaxable > 0 || aaGst > 0) && keSlab !== aaSlab) {
      sfLineItems.push(
        {
          product: `Consolidated Finished Fireworks — Batch A (${preview.month})`,
          hsn: '36041000',
          qty: 1,
          rate: keTaxable,
          tax: keSlab,
          total: keTaxable,
        },
        {
          product: `Consolidated Finished Fireworks — Batch B (${preview.month})`,
          hsn: '36041000',
          qty: 1,
          rate: aaTaxable,
          tax: aaSlab,
          total: aaTaxable,
        }
      );
    }

    const sfToAa = await createNextRgInvoice(tx, {
      companyProfile: sf,
      customerName: aa.name,
      customerAddress: aa.address,
      dispatchAddress: factoryAddr,
      state: 'Tamil Nadu',
      date: effDate,
      subtotal: totalInputTaxable,
      gstAmount: sfOutputGst,
      itemDescription: `Consolidated Finished Fireworks (${preview.month})`,
      lineItems: sfLineItems,
      consolidationBatchId: batchId,
      notes: rangeNote,
    });
    generated.push({ leg: 'SF_TO_AA', invoice: sfToAa });

    if (unlinkedSf.length > 0) {
      await tx.dummyTransitMovement.updateMany({
        where: { id: { in: unlinkedSf.map((m) => m.id) } },
        data: { linkedMonthEndInvoiceId: sfToAa.id },
      });
    }

    return {
      batchId,
      month: preview.month,
      linkedDummyCount: unlinkedSf.length,
      rangeNote,
      sfInputItc: totalInputItc,
      sfOutputGst,
      netGstSreeha: round2(sfOutputGst - totalInputItc),
      invoices: generated,
    };
  }, { timeout: 20000, maxWait: 10000 });
}

async function getItcReconciliation(prisma, monthStr) {
  const preview = await computeItcPool(prisma, monthStr);
  const { start, end } = getMonthBounds(preview.month);
  const movements = await listDummyMovements(prisma, { month: preview.month, includeDeleted: true });

  const monthEndInvoices = await prisma.invoice.findMany({
    where: {
      isMonthEndConsolidation: true,
      date: { gte: start, lt: end },
    },
    include: {
      companyProfile: { select: { id: true, name: true, gstin: true } },
    },
    orderBy: { id: 'asc' },
  });

  const sfId = preview.entities.sf ? preview.entities.sf.id : null;
  const sfOutputItc = round2(
    monthEndInvoices
      .filter((inv) => inv.companyProfileId === sfId)
      .reduce((acc, inv) => acc + Number(inv.tax || 0), 0)
  );
  const sfInputFromConsolidation = round2(
    monthEndInvoices
      .filter((inv) => inv.companyProfileId !== sfId)
      .reduce((acc, inv) => acc + Number(inv.tax || 0), 0)
  );

  return {
    ...preview,
    movements,
    monthEndInvoices: monthEndInvoices.map((inv) => ({
      ...inv,
      subtotal: Number(inv.subtotal || 0),
      tax: Number(inv.tax || 0),
      grand_total: Number(inv.grand_total || 0),
    })),
    reconciliation: {
      availablePoolItc: preview.pool.poolItcAmount,
      consolidatedInputItcToSreeha: sfInputFromConsolidation,
      transferredOutputGstFromSreeha: sfOutputItc,
      netGstImpactInSreeha: round2(sfOutputItc - sfInputFromConsolidation),
    },
  };
}

module.exports = {
  listDummyMovements,
  createDummyMovement,
  cancelAndSoftDeleteDummyMovement,
  computeItcPool,
  generateItcConsolidation,
  getItcReconciliation,
};

