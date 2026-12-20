function round2(n) {
  return Math.round((Number(n || 0) + Number.EPSILON) * 100) / 100;
}

function normalizeDocNo(val) {
  return String(val || '').trim().toUpperCase();
}

function isPortalCancelled(status) {
  const s = String(status || '').trim().toUpperCase();
  return s === 'CNL' || s === 'CANCELLED' || s === 'CANCELED';
}

function isPortalActive(status) {
  const s = String(status || '').trim().toUpperCase();
  return s === 'ACT' || s === 'ACTIVE' || s === 'Y';
}

function buildPortalIndex(portalDayResults = []) {
  const byDocNo = new Map();
  const byEwbNo = new Map();
  for (const day of portalDayResults) {
    const items = Array.isArray(day?.data) ? day.data : [];
    for (const item of items) {
      if (!item || typeof item !== 'object') continue;
      const docNo = normalizeDocNo(item.docNo || item.docNum || item.DocNo);
      const ewbNo = String(item.ewbNo || item.ewayBillNo || item.EwbNo || '').trim();
      const rec = {
        ewbNo,
        docNo,
        status: String(item.status || item.ewbStatus || 'ACT').trim().toUpperCase(),
        ewayBillDate: item.ewayBillDate || item.ewbDate || day.date || null,
        validUpto: item.validUpto || null,
        vehicleNo: String(item.vehicleNo || '').trim(),
        fromGstin: String(item.fromGstin || item.userGstin || '').trim().toUpperCase(),
        raw: item,
      };
      if (docNo) byDocNo.set(docNo, rec);
      if (ewbNo) byEwbNo.set(ewbNo, rec);
    }
  }
  return { byDocNo, byEwbNo };
}

async function buildEwayBillMonitor(prisma, {
  days = 15,
  companyProfileId = null,
  portalDayResults = [],
  configuredWbGstin = '',
} = {}) {
  const cleanDays = Math.min(30, Math.max(1, parseInt(days, 10) || 15));
  const since = new Date();
  since.setDate(since.getDate() - cleanDays);
  since.setHours(0, 0, 0, 0);

  const compFilter = companyProfileId ? { companyProfileId: parseInt(companyProfileId, 10) } : {};

  const [profiles, invoices, dummyMovements] = await Promise.all([
    prisma.companyProfile.findMany({
      where: { status: 'Active' },
      include: { billingSeries: true },
      orderBy: { id: 'asc' },
    }),
    prisma.invoice.findMany({
      where: {
        ...compFilter,
        date: { gte: since },
      },
      include: {
        companyProfile: { select: { id: true, name: true, gstin: true } },
      },
      orderBy: [{ date: 'desc' }, { id: 'desc' }],
    }),
    prisma.dummyTransitMovement.findMany({
      where: {
        ...compFilter,
        dispatchDate: { gte: since },
      },
      include: {
        companyProfile: { select: { id: true, name: true, gstin: true } },
        linkedMonthEndInvoice: { select: { id: true, number: true } },
      },
      orderBy: [{ dispatchDate: 'desc' }, { id: 'desc' }],
    }),
  ]);

  const { byDocNo, byEwbNo } = buildPortalIndex(portalDayResults);
  const nowMs = Date.now();

  // 1. Mismatch Alerts: Soft-deleted DM in ERP, but still ACTIVE on Portal
  const mismatchAlerts = [];
  // 2. DM 24h Watch: Active DM movements
  const dm24hWatch = [];

  for (const m of dummyMovements) {
    const portalMatch =
      byDocNo.get(normalizeDocNo(m.seriesNo)) ||
      (m.ewbPartANo ? byEwbNo.get(String(m.ewbPartANo).trim()) : null);

    if (m.isDeleted && portalMatch && isPortalActive(portalMatch.status)) {
      mismatchAlerts.push({
        id: m.id,
        companyName: m.companyProfile?.name || m.fromEntity,
        seriesNo: m.seriesNo,
        erpStatus: 'Soft-Deleted in ERP',
        portalEwbNo: portalMatch.ewbNo || m.ewbPartANo || '',
        portalStatus: portalMatch.status,
      });
    }

    if (!m.isDeleted && m.ewbStatus === 'ACTIVE') {
      const createdMs = new Date(m.dispatchDate || m.createdAt).getTime();
      const hoursElapsed = Math.max(0, (nowMs - createdMs) / (1000 * 60 * 60));
      const hoursRemaining24h = Math.max(0, round2(24 - hoursElapsed));
      dm24hWatch.push({
        id: m.id,
        companyName: m.companyProfile?.name || m.fromEntity,
        seriesNo: m.seriesNo,
        route: `${m.fromEntity} → ${m.toEntity}`,
        itemSummary: m.itemSummary,
        ewbPartANo: m.ewbPartANo || portalMatch?.ewbNo || 'Manual',
        hoursRemaining24h,
        expiringSoon: hoursRemaining24h <= 4,
      });
    }
  }

  // 3. Part-A Only at Godown (15-day watch) + 4. Expired & Re-Taken
  const partAAtGodown = [];
  const expiredAndRetaken = [];

  for (const inv of invoices) {
    const portalMatch =
      byDocNo.get(normalizeDocNo(inv.number)) ||
      (inv.ewayBillNo ? byEwbNo.get(String(inv.ewayBillNo).trim()) : null);

    const hasEwb = Boolean(inv.ewayBillNo || portalMatch?.ewbNo);
    const hasVehicle = Boolean(
      (inv.vehicleNo && inv.vehicleNo.trim().length > 0) ||
        (portalMatch?.vehicleNo && portalMatch.vehicleNo.trim().length > 0)
    );
    const cancelledOnPortal = portalMatch && isPortalCancelled(portalMatch.status);

    if (hasEwb && !hasVehicle && !cancelledOnPortal) {
      const invDateMs = new Date(inv.date || inv.createdAt).getTime();
      const daysElapsed = Math.max(0, Math.floor((nowMs - invDateMs) / (1000 * 60 * 60 * 24)));
      const daysLeft15 = Math.max(0, 15 - daysElapsed);
      partAAtGodown.push({
        id: inv.id,
        invoiceNo: inv.number,
        series: inv.series || '',
        settlementMode: inv.settlementMode || 'FULL',
        companyName: inv.companyProfile?.name || '',
        customer: inv.customer || '',
        ewbNo: inv.ewayBillNo || portalMatch?.ewbNo || '',
        date: inv.date,
        daysElapsed,
        daysLeft15,
        urgent: daysLeft15 <= 3,
      });
    }

    const hist = Array.isArray(inv.ewayBillHistory) ? inv.ewayBillHistory : [];
    if (hist.length > 0) {
      expiredAndRetaken.push({
        id: inv.id,
        invoiceNo: inv.number,
        customer: inv.customer || '',
        companyName: inv.companyProfile?.name || '',
        currentEwayBillNo: inv.ewayBillNo || '',
        historyCount: hist.length,
        previousEwbs: hist,
      });
    }
  }

  // 5. Monthly / Window Summary per (Company, Series)
  const summaryMap = new Map();
  const ensureSummaryRow = (companyName, series, isDummy) => {
    const key = `${companyName}::${series}`;
    if (!summaryMap.has(key)) {
      summaryMap.set(key, {
        companyName,
        series,
        isDummy,
        totalDocs: 0,
        aliveCount: 0,
        partAOnlyCount: 0,
        cancelledOrDeletedCount: 0,
        gstr1Table13: isDummy ? 'Excluded (Dummy)' : 'Included',
      });
    }
    return summaryMap.get(key);
  };

  for (const inv of invoices) {
    const row = ensureSummaryRow(
      inv.companyProfile?.name || 'Company',
      inv.series || 'REGULAR',
      false
    );
    row.totalDocs += 1;
    const portalMatch = byDocNo.get(normalizeDocNo(inv.number));
    if (portalMatch && isPortalCancelled(portalMatch.status)) {
      row.cancelledOrDeletedCount += 1;
    } else if (inv.ewayBillNo && !inv.vehicleNo) {
      row.partAOnlyCount += 1;
      row.aliveCount += 1;
    } else if (inv.ewayBillNo || portalMatch) {
      row.aliveCount += 1;
    }
  }

  for (const m of dummyMovements) {
    const row = ensureSummaryRow(
      m.companyProfile?.name || m.fromEntity,
      m.series || 'DM',
      true
    );
    row.totalDocs += 1;
    if (m.isDeleted || m.ewbStatus === 'CANCELLED_24H') {
      row.cancelledOrDeletedCount += 1;
    } else {
      row.aliveCount += 1;
    }
  }

  return {
    days: cleanDays,
    configuredWbGstin: String(configuredWbGstin || '').toUpperCase(),
    companies: profiles.map((p) => ({
      id: p.id,
      name: p.name,
      gstin: p.gstin,
      whitebooksConfigured:
        String(p.gstin || '').toUpperCase() === String(configuredWbGstin || '').toUpperCase(),
    })),
    buckets: {
      mismatchAlerts,
      dm24hWatch,
      partAAtGodown,
      expiredAndRetaken,
      monthlySummary: Array.from(summaryMap.values()),
    },
  };
}

module.exports = {
  buildEwayBillMonitor,
};
