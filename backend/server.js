const express = require('express');
const compression = require('compression');
const rateLimit = require('express-rate-limit');
const cors = require('cors');
const path = require('path');
const fs = require('fs');
const { PrismaClient } = require('@prisma/client');
const bcrypt = require('bcryptjs');
const jwt = require('jsonwebtoken');
require('dotenv').config();
const { createPresignedGetUrl } = require('./s3_signer');
const { planTripFreight, roundMoney } = require('./services/trip_freight');
const itcConsolidation = require('./services/itc_consolidation');
const ewayMonitor = require('./services/eway_monitor');

const app = express();
const prisma = new PrismaClient();

// Stock quantities may carry Kg fractions; keep them to 3 decimals.
function roundQty(value) {
  return Math.round((Number(value) || 0) * 1000) / 1000;
}

app.set('trust proxy', 1);
app.use(compression());
app.use(cors());
app.use(express.json());

const webRoot = path.join(__dirname, 'public');
const indexHtmlPath = path.join(webRoot, 'index.html');
const hasWebBundle = fs.existsSync(indexHtmlPath);

if (hasWebBundle) {
  app.use(express.static(webRoot, {
    setHeaders: (res, filePath) => {
      const name = path.basename(filePath);
      if (
        name === 'index.html' ||
        name === 'flutter_bootstrap.js' ||
        name === 'flutter_service_worker.js' ||
        name === 'version.json' ||
        name === 'main.dart.js' ||
        name.endsWith('.js') ||
        name.endsWith('.json') ||
        name.endsWith('.html')
      ) {
        res.setHeader('Cache-Control', 'no-cache, no-store, must-revalidate');
        res.setHeader('Pragma', 'no-cache');
        res.setHeader('Expires', '0');
      }
      if (filePath.endsWith('.mjs')) {
        res.setHeader('Content-Type', 'application/javascript; charset=utf-8');
      } else if (filePath.endsWith('.wasm')) {
        res.setHeader('Content-Type', 'application/wasm');
      }
    }
  }));
}

const JWT_SECRET = process.env.JWT_SECRET || 'crackers-erp-super-secret-key-2026';

// Seed Admin User
async function seedAdmin() {
  try {
    const adminExists = await prisma.user.findFirst({ where: { role: 'ADMIN' } });
    if (!adminExists) {
      const hashedPin = await bcrypt.hash('1234', 10);
      await prisma.user.create({
        data: {
          username: 'admin',
          pin: hashedPin,
          role: 'ADMIN',
          status: 'Active',
          permissions: {
            "billing": { "view": true, "add": true, "edit": true, "delete": true },
            "customers": { "view": true, "add": true, "edit": true, "delete": true },
            "suppliers": { "view": true, "add": true, "edit": true, "delete": true },
            "products": { "view": true, "add": true, "edit": true, "delete": true },
            "transporters": { "view": true, "add": true, "edit": true, "delete": true },
            "godowns": { "view": true, "add": true, "edit": true, "delete": true },
            "purchase": { "view": true, "add": true, "edit": true, "delete": true },
            "stock": { "view": true, "add": true, "edit": true, "delete": true },
            "vehicles": { "view": true, "add": true, "edit": true, "delete": true },
            "transfers": { "view": true, "add": true, "edit": true, "delete": true },
            "production": { "view": true, "add": true, "edit": true, "delete": true },
            "materials": { "view": true, "add": true, "edit": true, "delete": true },
            "machines": { "view": true, "add": true, "edit": true, "delete": true },
            "reports": { "view": true, "add": true, "edit": true, "delete": true },
            "employees": { "view": true, "add": true, "edit": true, "delete": true },
            "payroll": { "view": true, "add": true, "edit": true, "delete": true }
          }
        }
      });
      console.log('Seeded default admin user (admin / 1234)');
    }
  } catch (err) {
    console.error('Error seeding admin:', err);
  }
}
seedAdmin();

// Rate limiter for PIN login protection
const loginLimiter = rateLimit({
  windowMs: 15 * 60 * 1000, // 15 minutes
  max: 15, // Max 15 attempts per IP per 15 minutes
  standardHeaders: true,
  legacyHeaders: false,
  message: { error: 'Too many login attempts. Please try again after 15 minutes.' }
});

// Auth Routes
app.post('/api/login', loginLimiter, async (req, res) => {
  const { username, pin } = req.body;
  try {
    const user = await prisma.user.findUnique({ where: { username } });
    if (!user) return res.status(401).json({ error: 'Invalid username or PIN' });
    if (user.status !== 'Active') return res.status(401).json({ error: 'Account is inactive' });

    const validPin = await bcrypt.compare(pin, user.pin);
    if (!validPin) return res.status(401).json({ error: 'Invalid username or PIN' });

    const token = jwt.sign({ id: user.id, username: user.username, role: user.role }, JWT_SECRET, { expiresIn: '24h' });
    
    // Don't send PIN hash back
    const { pin: _, ...userWithoutPin } = user;
    res.json({ token, user: userWithoutPin });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Health check endpoint for cron jobs (Render keep-alive)
app.get('/api/ping', (req, res) => {
  res.status(200).send('pong');
});

// Tamil transliteration candidate suggestions (Google Input Tools proxy with timeout)
app.get('/api/transliterate/tamil', async (req, res) => {
  const text = (req.query.text || '').trim();
  if (!text) return res.json({ candidates: [] });
  try {
    const url = `https://inputtools.google.com/request?text=${encodeURIComponent(text)}&itc=ta-t-i0-und&num=5`;
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 2500);
    const resp = await fetch(url, { signal: timer.signal });
    clearTimeout(timer);
    if (!resp.ok) return res.json({ candidates: [] });
    const data = await resp.json();
    if (Array.isArray(data) && data[0] === 'SUCCESS' && data[1]?.[0]?.[1]) {
      return res.json({ candidates: data[1][0][1] });
    }
    return res.json({ candidates: [] });
  } catch (_) {
    return res.json({ candidates: [] });
  }
});

function getAppReleaseConfig() {
  const bucketEndpoint = process.env.AWS_ENDPOINT_URL || '';
  const bucketName = process.env.AWS_S3_BUCKET_NAME || '';
  const accessKeyId = process.env.AWS_ACCESS_KEY_ID || '';
  const secretAccessKey = process.env.AWS_SECRET_ACCESS_KEY || '';
  const region = process.env.AWS_DEFAULT_REGION || 'auto';
  const urlStyle = process.env.AWS_S3_URL_STYLE || 'virtual-host';

  const hasBucketConfig = Boolean(
    bucketEndpoint && bucketName && accessKeyId && secretAccessKey,
  );
  const apkKey = (process.env.APP_APK_KEY || '').trim();
  const directApkUrl = (process.env.APP_APK_URL || '').trim();
  const parsedCode = parseInt(process.env.APP_LATEST_VERSION_CODE || '1', 10);

  return {
    versionCode: Number.isFinite(parsedCode) && parsedCode > 0 ? parsedCode : 1,
    versionName: (process.env.APP_LATEST_VERSION_NAME || '1.0.0').trim(),
    mandatory:
      String(process.env.APP_UPDATE_MANDATORY || 'false').toLowerCase() ===
      'true',
    releaseNotes: (process.env.APP_UPDATE_NOTES || '').trim(),
    apkKey,
    directApkUrl,
    downloadAvailable: Boolean(
      directApkUrl ||
      (apkKey && hasBucketConfig) ||
      fs.existsSync(path.join(webRoot, 'Crackers-ERP-Supervisor.apk')) ||
      fs.existsSync(path.join(__dirname, '..', 'Crackers-ERP-Supervisor.apk')),
    ),
    bucket: hasBucketConfig
      ? {
          endpoint: bucketEndpoint,
          bucketName,
          region,
          accessKeyId,
          secretAccessKey,
          urlStyle,
        }
      : null,
  };
}

function getRequestOrigin(req) {
  const proto = String(req.headers['x-forwarded-proto'] || req.protocol || 'https')
    .split(',')[0]
    .trim();
  const host = req.get('host');
  return `${proto}://${host}`;
}

app.get('/api/app/version', (req, res) => {
  const cfg = getAppReleaseConfig();
  res.setHeader('Cache-Control', 'no-store');
  res.json({
    versionCode: cfg.versionCode,
    versionName: cfg.versionName,
    mandatory: cfg.mandatory,
    releaseNotes: cfg.releaseNotes,
    downloadAvailable: cfg.downloadAvailable,
    downloadUrl: cfg.downloadAvailable
      ? `${getRequestOrigin(req)}/api/app/download`
      : null,
  });
});

app.get('/api/app/download', (req, res) => {
  const cfg = getAppReleaseConfig();
  res.setHeader('Cache-Control', 'no-store');

  if (cfg.apkKey && cfg.bucket) {
    try {
      const signedUrl = createPresignedGetUrl({
        ...cfg.bucket,
        key: cfg.apkKey,
        expiresSeconds: 600,
        downloadFilename: `crackers-erp-${cfg.versionName}.apk`,
      });
      return res.redirect(302, signedUrl);
    } catch (err) {
      return res.status(500).json({ error: err.message });
    }
  }

  if (cfg.directApkUrl) {
    return res.redirect(302, cfg.directApkUrl);
  }

  const pubApkPath = path.join(webRoot, 'Crackers-ERP-Supervisor.apk');
  const rootApkPath = path.join(__dirname, '..', 'Crackers-ERP-Supervisor.apk');
  const localApkPath = fs.existsSync(pubApkPath)
    ? pubApkPath
    : (fs.existsSync(rootApkPath) ? rootApkPath : null);
  if (localApkPath) {
    return res.download(localApkPath, `crackers-erp-${cfg.versionName}.apk`);
  }

  return res.status(404).json({ error: 'No APK release published yet.' });
});

// --- SECURITY MIDDLEWARE ---
const authenticateToken = (req, res, next) => {
  const authHeader = req.headers['authorization'];
  const token = authHeader && authHeader.split(' ')[1];
  if (!token) return res.status(401).json({ error: 'Access denied. No token provided.' });

  jwt.verify(token, JWT_SECRET, (err, user) => {
    if (err) return res.status(403).json({ error: 'Invalid or expired token.' });
    req.user = user;
    next();
  });
};

const requireAdmin = (req, res, next) => {
  if (req.user && req.user.role === 'ADMIN') {
    next();
  } else {
    return res.status(403).json({ error: 'Admin privileges required.' });
  }
};

const isAdminUser = (req) => req.user && req.user.role === 'ADMIN';
const isSupervisorUser = (req) => req.user && req.user.role === 'SUPERVISOR';
const isRepUser = (req) => req.user && req.user.role === 'REP';

const SUPERVISOR_MODULE_ACTIONS = {
  production: ['view', 'add', 'edit', 'delete'],
  employees: ['view', 'add', 'edit'],
  advances: ['view', 'add'],
  factory_orders: ['view'],
  products_wip: ['view'],
  packing: ['view', 'add'],
  dispatch: ['view', 'add']
};

const canAccessModule = async (req, mod, action = 'view') => {
  if (!req.user) return false;
  if (isAdminUser(req)) return true;
  if (isSupervisorUser(req)) {
    return Boolean(SUPERVISOR_MODULE_ACTIONS[mod]?.includes(action));
  }
  if (req.user.role === 'STAFF') {
    const dbUser = await prisma.user.findUnique({
      where: { id: req.user.id },
      select: { permissions: true, status: true }
    });
    if (!dbUser || dbUser.status !== 'Active') return false;
    return Boolean(dbUser.permissions?.[mod]?.[action]);
  }
  return false;
};

const normalizeUtcDate = (dateInput) => {
  const dateStr = String(dateInput || '').split('T')[0];
  if (!/^\d{4}-\d{2}-\d{2}$/.test(dateStr)) {
    return new Date(dateInput);
  }
  return new Date(`${dateStr}T00:00:00.000Z`);
};

const getUtcDayBounds = (dateInput) => {
  const dateStr = String(dateInput || '').split('T')[0];
  return {
    start: new Date(`${dateStr}T00:00:00.000Z`),
    end: new Date(`${dateStr}T23:59:59.999Z`)
  };
};

const sanitizeEmployeeForRole = (emp, req) => {
  if (!emp || !isSupervisorUser(req)) return emp;
  return {
    ...emp,
    salary: null
  };
};

const sanitizeProductionForRole = (record, req) => {
  if (!record || !isSupervisorUser(req)) return record;
  return {
    ...record,
    totalAmount: null,
    employee: record.employee ? sanitizeEmployeeForRole(record.employee, req) : record.employee,
    items: Array.isArray(record.items)
      ? record.items.map((item) => ({
          ...item,
          pieceRate: null,
          total: null
        }))
      : record.items
  };
};

// Apply authentication to all /api routes below this point
app.use('/api', authenticateToken);

// Current Authenticated User Profile
app.get('/api/me', async (req, res) => {
  try {
    const user = await prisma.user.findUnique({
      where: { id: req.user.id },
      select: { id: true, username: true, role: true, permissions: true, status: true, createdAt: true }
    });
    if (!user || user.status !== 'Active') {
      return res.status(401).json({ error: 'User account is inactive or missing.' });
    }
    res.json({ user });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Apply admin requirement to sensitive routes
app.use('/api/users', requireAdmin);
app.use('/api/system-credentials', requireAdmin);
// ---------------------------

// User Management Routes
app.get('/api/users', async (req, res) => {
  try {
    const users = await prisma.user.findMany({
      select: { id: true, username: true, role: true, permissions: true, status: true, createdAt: true }
    });
    res.json(users);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/reps', async (req, res) => {
  try {
    const reps = await prisma.user.findMany({
      where: { role: 'REP', status: 'Active' },
      select: { id: true, username: true }
    });
    res.json(reps);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/users', async (req, res) => {
  const { id, username, pin, role, status, permissions } = req.body;
  try {
    let hashedPin = undefined;
    if (pin) {
      hashedPin = await bcrypt.hash(pin, 10);
    }
    
    if (id) {
      // Update
      const dataToUpdate = { username, role, status, permissions };
      if (hashedPin) dataToUpdate.pin = hashedPin;
      
      const user = await prisma.user.update({
        where: { id: parseInt(id) },
        data: dataToUpdate
      });
      res.json(user);
    } else {
      // Create
      if (!pin) return res.status(400).json({ error: 'PIN is required for new users' });
      const user = await prisma.user.create({
        data: { username, pin: hashedPin, role, status, permissions }
      });
      res.json(user);
    }
  } catch (err) {
    if (err.code === 'P2002') return res.status(400).json({ error: 'Username already exists' });
    res.status(500).json({ error: err.message });
  }
});

app.delete('/api/users/:id', async (req, res) => {
  try {
    await prisma.user.delete({ where: { id: parseInt(req.params.id) } });
    res.json({ message: 'User deleted' });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Customers Routes
app.get('/api/customers', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const where = {};
    if (req.user && req.user.role === 'REP') {
      where.repId = req.user.id;
    }
    const customers = await prisma.customer.findMany({ where });
    res.json(customers);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/customers', async (req, res) => {
  if (isSupervisorUser(req)) {
    return res.status(403).json({ error: 'Access denied.' });
  }
  const { id, name, mobile, reference, address, city, district, state, pincode, id_number, gstin, status, addresses, repId } = req.body;
  const currentStatus = status || 'Active';
  const parsedId = id ? parseInt(id, 10) : 0;
  const cleanName = String(name || '').trim().replace(/\s+/g, ' ');
  const cleanGstin = String(gstin || 'URP').trim().toUpperCase() || 'URP';
  try {
    if (!cleanName) {
      return res.status(400).json({ error: 'Customer name is required.' });
    }
    if (cleanGstin !== 'URP') {
      if (cleanGstin.length !== 15) {
        return res.status(400).json({ error: 'GSTIN must be 15 characters (or URP).' });
      }
      const existingByGstin = await prisma.customer.findFirst({
        where: {
          gstin: { equals: cleanGstin, mode: 'insensitive' },
          ...(parsedId > 0 ? { id: { not: parsedId } } : {})
        },
        select: { id: true, name: true }
      });
      if (existingByGstin) {
        return res.status(400).json({
          error: `GSTIN ${cleanGstin} is already registered to "${existingByGstin.name}".`
        });
      }
    }

    const dataObj = { 
      name: cleanName, mobile, reference, address, city, district, state, pincode, id_number, gstin: cleanGstin, status: currentStatus, addresses,
      repId: repId ? parseInt(repId) : null
    };

    if (parsedId > 0) {
      const customer = await prisma.customer.update({
        where: { id: parsedId },
        data: dataObj
      });
      return res.json(customer);
    } else {
      const customer = await prisma.customer.upsert({
        where: { name: cleanName },
        update: dataObj,
        create: dataObj,
      });
      return res.json(customer);
    }
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Suppliers Routes
app.get('/api/suppliers', async (req, res) => {
  try {
    const suppliers = await prisma.supplier.findMany();
    res.json(suppliers);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/suppliers', async (req, res) => {
  const { id, name, mobile, type, address, city, district, state, pincode, id_number, gstin, status, addresses } = req.body;
  const parsedId = id ? parseInt(id, 10) : 0;
  const cleanName = String(name || '').trim().replace(/\s+/g, ' ');
  const currentStatus = status === 'Inactive' ? 'Inactive' : 'Active';
  try {
    const allowed = await canAccessModule(req, 'suppliers', parsedId > 0 ? 'edit' : 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    if (!cleanName) {
      return res.status(400).json({ error: 'Supplier name is required.' });
    }

    const dup = await prisma.supplier.findFirst({
      where: {
        name: { equals: cleanName, mode: 'insensitive' },
        ...(parsedId > 0 ? { id: { not: parsedId } } : {})
      }
    });
    if (dup) {
      return res.status(400).json({ error: `Supplier "${dup.name}" already exists.` });
    }

    const supplier = await prisma.$transaction(async (tx) => {
      const dataPayload = {
        name: cleanName,
        mobile: mobile ? String(mobile).trim() : null,
        type: type ? String(type).trim() : 'Raw Material',
        address: address ? String(address).trim() : null,
        city: city ? String(city).trim() : null,
        district: district ? String(district).trim() : null,
        state: state ? String(state).trim() : null,
        pincode: pincode ? String(pincode).trim() : null,
        id_number: id_number ? String(id_number).trim() : null,
        gstin: gstin ? String(gstin).trim().toUpperCase() : null,
        status: currentStatus,
        addresses: addresses ?? undefined
      };

      if (parsedId > 0) {
        const existing = await tx.supplier.findUnique({ where: { id: parsedId } });
        if (!existing) throw new Error('Supplier not found.');
        const updated = await tx.supplier.update({
          where: { id: parsedId },
          data: dataPayload
        });
        await writeAuditLog(tx, req, {
          module: 'Supplier',
          action: 'UPDATE',
          recordId: updated.id,
          summary: `Updated supplier "${updated.name}"`,
          beforeData: { id: existing.id, name: existing.name, status: existing.status },
          afterData: { id: updated.id, name: updated.name, status: updated.status }
        });
        return updated;
      }

      const created = await tx.supplier.create({ data: dataPayload });
      await writeAuditLog(tx, req, {
        module: 'Supplier',
        action: 'CREATE',
        recordId: created.id,
        summary: `Created supplier "${created.name}"`,
        afterData: { id: created.id, name: created.name, status: created.status }
      });
      return created;
    });
    res.json(supplier);
  } catch (err) {
    const code = err.message === 'Supplier not found.' ? 404 : 400;
    res.status(code).json({ error: err.message });
  }
});

// Products Routes
app.get('/api/products', async (req, res) => {
  try {
    // Supervisor Restriction Logic: WIP factory items only, with all rupee rates hidden
    if (isSupervisorUser(req)) {
      const wipProducts = await prisma.product.findMany({
        where: { type: 'WIP' },
        orderBy: [
          { category: 'asc' },
          { subCategory: 'asc' },
          { name: 'asc' }
        ]
      });
      return res.json(
        wipProducts.map((p) => ({
          ...p,
          rate: null,
          tax: null
        }))
      );
    }

    const products = await prisma.product.findMany();
    
    // Rep Restriction Logic
    if (req.user && req.user.role === 'REP') {
      const repUser = await prisma.user.findUnique({ where: { id: req.user.id }, select: { permissions: true } });
      const allowedCategories = repUser?.permissions?.allowedCategories;
      if (Array.isArray(allowedCategories) && allowedCategories.length > 0) {
        const filteredProducts = products.filter(p => 
          allowedCategories.includes(p.category) || allowedCategories.includes(p.subCategory)
        );
        return res.json(filteredProducts);
      } else if (Array.isArray(allowedCategories) && allowedCategories.length === 0) {
        // If explicitly restricted to 0 categories, they see nothing
        return res.json([]);
      }
    }
    
    res.json(products);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Customer Prices Route
app.get('/api/customers/:id/prices', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const prices = await prisma.customerPrice.findMany({
      where: { customerId: parseInt(req.params.id) }
    });
    res.json(prices);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/customers/:id/prices', requireAdmin, async (req, res) => {
  const { prices } = req.body; // Array of { productId, rate }
  const customerId = parseInt(req.params.id);
  
  try {
    await prisma.$transaction(async (tx) => {
      // Clear old prices for these products or all?
      // Better to upsert individual rows to not lose data on partial saves, 
      // but if the UI sends the whole sheet, we can clear and recreate.
      await tx.customerPrice.deleteMany({
        where: { customerId }
      });
      
      const validPrices = prices.filter(p => p.rate !== null && p.rate !== undefined && p.rate !== '');
      if (validPrices.length > 0) {
        await tx.customerPrice.createMany({
          data: validPrices.map(p => ({
            customerId,
            productId: parseInt(p.productId),
            rate: parseFloat(p.rate)
          }))
        });
      }
    });
    res.json({ success: true });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/products/next-code', async (req, res) => {
  try {
    const { type } = req.query;
    const prefix = type || 'INV';
    
    const products = await prisma.product.findMany({ select: { code: true } });
    
    const maxNum = products.reduce((max, p) => {
      if (p.code.startsWith(prefix)) {
        const match = p.code.match(/(\d+)$/);
        if (match) {
          const num = parseInt(match[1]);
          return num > max ? num : max;
        }
      }
      return max;
    }, 0);
    
    const nextNum = maxNum + 1;
    const nextCode = `${prefix}${String(nextNum).padStart(3, '0')}`;
    res.json({ code: nextCode });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/products', async (req, res) => {
  if (isSupervisorUser(req)) {
    return res.status(403).json({ error: 'Access denied.' });
  }
  const { id, code, name, type, category, subCategory, hsn, tax, rate, boxesPerCase, unit_qty, unit, pack_unit, status, factoryAliasId } = req.body;
  const parsedId = id ? parseInt(id, 10) : 0;
  const cleanCode = String(code || '').trim().toUpperCase();
  const cleanName = String(name || '').trim();
  const cleanType = String(type || 'INV').trim().toUpperCase();

  try {
    const allowed = await canAccessModule(req, 'products', parsedId > 0 ? 'edit' : 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    if (!cleanCode || !cleanName) {
      return res.status(400).json({ error: 'Product Code and Name are required.' });
    }

    const dupCode = await prisma.product.findFirst({
      where: {
        code: { equals: cleanCode, mode: 'insensitive' },
        ...(parsedId > 0 ? { id: { not: parsedId } } : {})
      }
    });
    if (dupCode) {
      return res.status(400).json({ error: `Product code "${cleanCode}" already exists.` });
    }

    const dupName = await prisma.product.findFirst({
      where: {
        type: cleanType,
        name: { equals: cleanName, mode: 'insensitive' },
        ...(parsedId > 0 ? { id: { not: parsedId } } : {})
      }
    });
    if (dupName) {
      return res.status(400).json({ error: `Product "${dupName.name}" already exists under ${cleanType}.` });
    }

    const product = await prisma.$transaction(async (tx) => {
      const dataPayload = {
        code: cleanCode,
        name: cleanName,
        type: cleanType,
        category: category ? String(category).trim() : null,
        subCategory: subCategory ? String(subCategory).trim() : null,
        hsn: String(hsn || '3604').trim() || '3604',
        tax: tax ?? 18,
        rate: rate ?? 0,
        boxesPerCase: Math.max(1, parseInt(boxesPerCase, 10) || 1),
        unit_qty: Math.max(1, parseInt(unit_qty, 10) || 1),
        unit: String(unit || 'Case').trim() || 'Case',
        pack_unit: pack_unit ? String(pack_unit).trim() : null,
        status: status === 'Inactive' ? 'Inactive' : 'Active',
        factoryAliasId: factoryAliasId ? parseInt(factoryAliasId, 10) : null
      };

      if (parsedId > 0) {
        const existing = await tx.product.findUnique({ where: { id: parsedId } });
        if (!existing) throw new Error('Product not found.');

        const updated = await tx.product.update({
          where: { id: parsedId },
          data: dataPayload
        });

        const oldName = String(existing.name || '').trim();
        if (oldName && oldName !== cleanName) {
          // 1. Cascade StockLedger rows safely (merging if destination row already exists in same godown)
          const ledgerRows = await tx.stockLedger.findMany({
            where: {
              OR: [
                { productId: parsedId },
                { product: { equals: oldName, mode: 'insensitive' } }
              ]
            }
          });
          for (const row of ledgerRows) {
            if (row.product === cleanName) continue;
            const conflict = await tx.stockLedger.findUnique({
              where: { godownId_product: { godownId: row.godownId, product: cleanName } }
            });
            if (conflict && conflict.id !== row.id) {
              const mergedQty = roundQty(conflict.qty + row.qty);
              const mergedValue = Number((parseFloat(conflict.value) + parseFloat(row.value)).toFixed(2));
              await tx.stockLedger.update({
                where: { id: conflict.id },
                data: {
                  productId: parsedId,
                  qty: mergedQty,
                  value: mergedValue,
                  avgRate: mergedQty > 0 ? mergedValue / mergedQty : conflict.avgRate
                }
              });
              await tx.stockLedger.delete({ where: { id: row.id } });
            } else {
              await tx.stockLedger.update({
                where: { id: row.id },
                data: { productId: parsedId, product: cleanName }
              });
            }
          }

          // 2. Cascade PurchaseItem, StockTransferItem, SalesOrderItem
          await tx.purchaseItem.updateMany({
            where: {
              OR: [
                { productId: parsedId },
                { product: { equals: oldName, mode: 'insensitive' } }
              ]
            },
            data: { productId: parsedId, product: cleanName }
          });
          await tx.stockTransferItem.updateMany({
            where: {
              OR: [
                { productId: parsedId },
                { product: { equals: oldName, mode: 'insensitive' } }
              ]
            },
            data: { productId: parsedId, product: cleanName }
          });
          await tx.salesOrderItem.updateMany({
            where: { product: { equals: oldName, mode: 'insensitive' } },
            data: { product: cleanName }
          });

          // 3. For WIP items, cascade DailyProductionItem.itemName within same department
          if (cleanType === 'WIP') {
            await tx.dailyProductionItem.updateMany({
              where: { itemName: { equals: oldName, mode: 'insensitive' } },
              data: { itemName: cleanName }
            });
          }
        }

        await writeAuditLog(tx, req, {
          module: 'Product',
          action: 'UPDATE',
          recordId: updated.id,
          summary: oldName !== cleanName
            ? `Updated & renamed product "${oldName}" -> "${cleanName}" (${cleanCode})`
            : `Updated product "${cleanName}" (${cleanCode})`,
          beforeData: { id: existing.id, code: existing.code, name: existing.name, rate: Number(existing.rate || 0), status: existing.status },
          afterData: { id: updated.id, code: updated.code, name: updated.name, rate: Number(updated.rate || 0), status: updated.status }
        });

        return updated;
      }

      const created = await tx.product.create({ data: dataPayload });
      await writeAuditLog(tx, req, {
        module: 'Product',
        action: 'CREATE',
        recordId: created.id,
        summary: `Created ${cleanType} product "${cleanName}" (${cleanCode})`,
        afterData: { id: created.id, code: created.code, name: created.name, rate: Number(created.rate || 0), status: created.status }
      });
      return created;
    });

    res.json(product);
  } catch (err) {
    const code = err.message === 'Product not found.' ? 404 : 400;
    res.status(code).json({ error: err.message });
  }
});

// Invoices Routes
app.get('/api/invoices/:number', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const invoice = await prisma.invoice.findUnique({
      where: { number: req.params.number },
      include: { items: true, charges: true, companyProfile: true }
    });
    if (!invoice) return res.status(404).json({ error: 'Invoice not found' });
    res.json(invoice);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/invoices', async (req, res) => {
  if (isSupervisorUser(req)) {
    return res.status(403).json({ error: 'Access denied.' });
  }
  const { isEdit, series, number, date, customer, customerAddress, state, vehicleNo, distance, transporterId, ewayBillNo, companyProfileId, dispatchAddress, settlementMode, isMonthEndConsolidation, consolidationBatchId, notes, subtotal, cgst, sgst, igst, tax, grand_total, items, charges, repId } = req.body;
  try {
    const cleanNumber = String(number || '').trim();
    if (!cleanNumber) {
      return res.status(400).json({ error: 'Invoice number is required.' });
    }
    const existingInv = await prisma.invoice.findUnique({ where: { number: cleanNumber } });
    if (existingInv && !isEdit) {
      return res.status(400).json({
        error: `Document ${cleanNumber} already exists. Open it from Billing History to edit.`
      });
    }
    const allowed = await canAccessModule(req, 'billing', existingInv ? 'edit' : 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const invoice = await prisma.$transaction(async (tx) => {
      const isNew = !existingInv;
      
      const resolvedSettlementMode = settlementMode
        ? String(settlementMode).trim().toUpperCase()
        : (String(series || '').toUpperCase().startsWith('TRANS/') ? 'TAX_ONLY' : 'FULL');
      const dataObj = { 
        series, date: new Date(date), customer, customerAddress, state, vehicleNo, distance: distance ? parseInt(distance) : null, transporterId, ewayBillNo, companyProfileId: companyProfileId ? parseInt(companyProfileId) : null, dispatchAddress,
        settlementMode: resolvedSettlementMode,
        isMonthEndConsolidation: Boolean(isMonthEndConsolidation),
        consolidationBatchId: consolidationBatchId || null,
        notes: notes || null,
        subtotal, cgst, sgst, igst, tax, grand_total,
        repId: repId ? parseInt(repId) : null
      };

      const inv = await tx.invoice.upsert({
        where: { number: cleanNumber },
        update: dataObj,
        create: { number: cleanNumber, ...dataObj },
      });

      if (isNew && series && companyProfileId) {
        const billingSeries = await tx.billingSeries.findFirst({
          where: { companyProfileId: parseInt(companyProfileId), prefix: series }
        });
        if (billingSeries) {
          let remaining = number;
          if (number.startsWith(series)) {
            remaining = number.substring(series.length);
          }
          const match = remaining.match(/(\d+)/);
          const parsedNum = match ? parseInt(match[1]) : 0;
          
          if (parsedNum >= billingSeries.lastNumber) {
            await tx.billingSeries.update({
              where: { id: billingSeries.id },
              data: { lastNumber: parsedNum }
            });
          }
        }
      }

      // Clear old items and charges if updating
      await tx.invoiceItem.deleteMany({ where: { invoiceId: inv.id } });
      await tx.invoiceCharge.deleteMany({ where: { invoiceId: inv.id } });

      // Insert new items
      if (items && items.length > 0) {
        await tx.invoiceItem.createMany({
          data: items.map(item => ({
            invoiceId: inv.id,
            productId: item.productId || null,
            product: item.product,
            hsn: item.hsn,
            qty: item.qty,
            rate: item.rate,
            tax: item.tax,
            total: item.total
          }))
        });
      }

      // Insert new charges
      if (charges && charges.length > 0) {
        await tx.invoiceCharge.createMany({
          data: charges.map(charge => ({
            invoiceId: inv.id,
            name: charge.name,
            source: charge.source,
            mode: charge.mode,
            type: charge.type,
            value: charge.value,
            amount: charge.amount
          }))
        });
      }

      await writeAuditLog(tx, req, {
        module: 'Billing',
        action: isNew ? 'CREATE' : 'UPDATE',
        recordId: inv.id,
        targetDate: date,
        summary: `${isNew ? 'Created' : 'Updated'} GST document ${cleanNumber} for ${customer || 'Customer'} (₹${Number(grand_total || 0).toFixed(2)})`,
        afterData: { id: inv.id, number: cleanNumber, customer, grand_total: Number(grand_total || 0) }
      });

      return inv;
    });
    res.json(invoice);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

const GST_STATE_CODES = {
  'jammu and kashmir': 1, 'himachal pradesh': 2, 'punjab': 3, 'chandigarh': 4,
  'uttarakhand': 5, 'haryana': 6, 'delhi': 7, 'rajasthan': 8, 'uttar pradesh': 9,
  'bihar': 10, 'sikkim': 11, 'arunachal pradesh': 12, 'nagaland': 13, 'manipur': 14,
  'mizoram': 15, 'tripura': 16, 'meghalaya': 17, 'assam': 18, 'west bengal': 19,
  'jharkhand': 20, 'odisha': 21, 'chhattisgarh': 22, 'madhya pradesh': 23,
  'gujarat': 24, 'dadra and nagar haveli and daman and diu': 26, 'maharashtra': 27,
  'karnataka': 29, 'goa': 30, 'lakshadweep': 31, 'kerala': 32, 'tamil nadu': 33,
  'puducherry': 34, 'andaman and nicobar islands': 35, 'telangana': 36, 'andhra pradesh': 37,
  'ladakh': 38
};

function resolveStateCode(gstin, stateName) {
  const cleanG = String(gstin || '').trim().toUpperCase();
  if (cleanG.length >= 2 && /^\d{2}/.test(cleanG)) {
    return parseInt(cleanG.slice(0, 2), 10);
  }
  const key = String(stateName || '').trim().toLowerCase();
  return GST_STATE_CODES[key] || 33;
}

function formatDdMmYyyy(dateVal) {
  const d = dateVal ? new Date(dateVal) : new Date();
  const dd = String(d.getUTCDate()).padStart(2, '0');
  const mm = String(d.getUTCMonth() + 1).padStart(2, '0');
  const yyyy = d.getUTCFullYear();
  return `${dd}/${mm}/${yyyy}`;
}

const whitebooksAuthCache = new Map();

function getWhitebooksConfig() {
  return {
    email: process.env.WHITEBOOKS_EMAIL?.trim() || '',
    username: process.env.WHITEBOOKS_USERNAME?.trim() || '',
    password: process.env.WHITEBOOKS_PASSWORD?.trim() || '',
    gstin: process.env.WHITEBOOKS_GSTIN?.trim().toUpperCase() || '',
    clientId: process.env.WHITEBOOKS_CLIENT_ID?.trim() || '',
    clientSecret: process.env.WHITEBOOKS_CLIENT_SECRET?.trim() || ''
  };
}

async function ensureWhitebooksSession({ force = false } = {}) {
  const { email, username, password, gstin, clientId, clientSecret } = getWhitebooksConfig();
  if (!email || !username || !password || !gstin || !clientId || !clientSecret) {
    return { ok: false, message: 'Whitebooks E-Way Bill credentials are not configured.' };
  }
  const lastAuth = whitebooksAuthCache.get(gstin) || 0;
  if (!force && (Date.now() - lastAuth) < 5 * 60 * 60 * 1000) {
    return { ok: true };
  }
  const authUrl = `https://api.whitebooks.in/ewaybillapi/v1.03/authenticate?email=${encodeURIComponent(email)}&username=${encodeURIComponent(username)}&password=${encodeURIComponent(password)}`;
  const authRes = await fetch(authUrl, {
    method: 'GET',
    headers: {
      'Content-Type': 'application/json',
      client_id: clientId,
      client_secret: clientSecret,
      gstin,
      ip_address: '127.0.0.1'
    }
  });
  let authData = {};
  try { authData = await authRes.json(); } catch (_) {}
  if (!authRes.ok || authData.status_cd === '0' || authData.status_cd === 0) {
    return {
      ok: false,
      message: authData.status_desc || authData.message || `Whitebooks auth failed (HTTP ${authRes.status})`,
      details: authData
    };
  }
  whitebooksAuthCache.set(gstin, Date.now());
  return { ok: true };
}

async function whitebooksRequest(url, { method = 'GET', body = null } = {}) {
  const { username, gstin, clientId, clientSecret } = getWhitebooksConfig();
  const session = await ensureWhitebooksSession();
  if (!session.ok) {
    const err = new Error(session.message);
    err.details = session.details;
    throw err;
  }

  const doFetch = async () => {
    const headers = {
      'Content-Type': 'application/json',
      client_id: clientId,
      client_secret: clientSecret,
      gstin,
      ip_address: '127.0.0.1'
    };
    if (username) headers['user_name'] = username;
    const response = await fetch(url, {
      method,
      headers,
      ...(body !== null ? { body: typeof body === 'string' ? body : JSON.stringify(body) } : {})
    });
    let data = {};
    try { data = await response.json(); } catch (_) { data = {}; }
    return { response, data };
  };

  let { response, data } = await doFetch();
  const desc = String(data.status_desc || data.message || '').toLowerCase();
  if ((!response.ok || data.status_cd === '0' || data.status_cd === 0) && desc.includes('token')) {
    const reAuth = await ensureWhitebooksSession({ force: true });
    if (reAuth.ok) {
      ({ response, data } = await doFetch());
    }
  }
  return { response, data };
}

// E-Way Bill Generation via Whitebooks v1.03 (matches Transport ERP pattern)
app.post('/api/invoices/:number/ewaybill', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const allowed =
      (await canAccessModule(req, 'billing', 'add')) ||
      (await canAccessModule(req, 'billing', 'edit'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const mode = String(req.body?.mode || 'FULL').trim().toUpperCase();
    const invoice = await prisma.invoice.findUnique({
      where: { number: req.params.number },
      include: { items: true, companyProfile: true }
    });
    if (!invoice) return res.status(404).json({ error: 'Invoice not found' });

    const email = process.env.WHITEBOOKS_EMAIL?.trim();
    const username = process.env.WHITEBOOKS_USERNAME?.trim();
    const password = process.env.WHITEBOOKS_PASSWORD?.trim();
    const wbGstin = process.env.WHITEBOOKS_GSTIN?.trim().toUpperCase();
    const clientId = process.env.WHITEBOOKS_CLIENT_ID?.trim();
    const clientSecret = process.env.WHITEBOOKS_CLIENT_SECRET?.trim();
    if (!email || !username || !password || !wbGstin || !clientId || !clientSecret) {
      return res.status(400).json({ error: 'Whitebooks E-Way Bill credentials are not configured.' });
    }

    const fromProf = invoice.companyProfile;
    const fromGstin = String(fromProf?.gstin || wbGstin).trim().toUpperCase();
    if (fromGstin !== wbGstin) {
      return res.status(400).json({
        error: `E-Way Bill API is configured for ${wbGstin}, not ${fromGstin}.`
      });
    }

    const customer = invoice.customer
      ? await prisma.customer.findFirst({
          where: { name: { equals: invoice.customer, mode: 'insensitive' } }
        })
      : null;

    const toGstin = String(customer?.gstin || 'URP').trim().toUpperCase() || 'URP';
    const extractPin = (text) => {
      const m = String(text || '').match(/\b(\d{6})\b/);
      return m ? parseInt(m[1], 10) : NaN;
    };
    const matchAddrByText = (primaryObj, extraList, addrText) => {
      const txt = String(addrText || '').trim();
      const pinInText = extractPin(txt);
      const extras = Array.isArray(extraList) ? extraList : [];
      if (Number.isFinite(pinInText)) {
        const hit = extras.find((a) => parseInt(String(a?.pincode || '').replace(/\D/g, ''), 10) === pinInText);
        if (hit) return { pincode: pinInText, city: hit.city || primaryObj?.city || '' };
        if (parseInt(String(primaryObj?.pincode || '').replace(/\D/g, ''), 10) !== pinInText) {
          return { pincode: pinInText, city: primaryObj?.city || '' };
        }
      }
      return {
        pincode: parseInt(String(primaryObj?.pincode || '').replace(/\D/g, ''), 10),
        city: primaryObj?.city || ''
      };
    };

    const resolvedFrom = matchAddrByText(fromProf, fromProf?.addresses, invoice.dispatchAddress);
    const resolvedTo = matchAddrByText(customer, customer?.addresses, invoice.customerAddress);
    const fromPin = resolvedFrom.pincode;
    const toPin = resolvedTo.pincode;
    if (!Number.isFinite(fromPin) || String(fromPin).length !== 6) {
      return res.status(400).json({ error: 'Company Profile 6-digit pincode is required for E-Way Bill.' });
    }
    if (!Number.isFinite(toPin) || String(toPin).length !== 6) {
      return res.status(400).json({ error: `Customer "${invoice.customer || ''}" 6-digit pincode is required in Customer Master for E-Way Bill.` });
    }

    const cleanVehicle = String(invoice.vehicleNo || '').replace(/\s+/g, '').toUpperCase();
    const transDist = parseInt(invoice.distance || 0, 10) || 0;
    if (mode !== 'PART_A' && !cleanVehicle) {
      return res.status(400).json({ error: 'Vehicle No is required for Full E-Way Bill (or choose Part-A).' });
    }

    let transporterId = String(invoice.transporterId || '').trim().toUpperCase();
    let transporterName = '';
    if (transporterId && /^\d+$/.test(transporterId)) {
      const tr = await prisma.transporter.findUnique({ where: { id: parseInt(transporterId, 10) } });
      if (tr) {
        transporterId = String(tr.gstin || '').trim().toUpperCase();
        transporterName = tr.name || '';
      }
    }

    const fromStateCode = resolveStateCode(fromGstin, fromProf?.state);
    const toStateCode = resolveStateCode(toGstin === 'URP' ? '' : toGstin, invoice.state || customer?.state);
    const isIntra = fromStateCode === toStateCode;

    const itemList = (invoice.items || []).map((it) => {
      const qty = Math.max(1, parseInt(it.qty || 1, 10));
      const taxable = Number(parseFloat(it.total || 0).toFixed(2));
      const taxPct = Number(parseFloat(it.tax || 18).toFixed(2));
      return {
        productName: String(it.product || 'Fireworks').slice(0, 100),
        productDesc: String(it.product || 'Fireworks').slice(0, 100),
        hsnCode: parseInt(String(it.hsn || '3604').replace(/\D/g, ''), 10) || 3604,
        quantity: qty,
        qtyUnit: 'BOX',
        cgstRate: isIntra ? Number((taxPct / 2).toFixed(2)) : 0,
        sgstRate: isIntra ? Number((taxPct / 2).toFixed(2)) : 0,
        igstRate: isIntra ? 0 : taxPct,
        cessRate: 0,
        cessNonadvol: 0,
        taxableAmount: taxable
      };
    });

    if (itemList.length === 0) {
      return res.status(400).json({ error: 'Invoice must have at least 1 item to generate an E-Way Bill.' });
    }

    const ewbPayload = {
      supplyType: 'O',
      subSupplyType: '1',
      docType: 'INV',
      docNo: invoice.number,
      docDate: formatDdMmYyyy(invoice.date),
      fromGstin,
      fromTrdName: String(fromProf?.name || '').slice(0, 100),
      fromAddr1: String(invoice.dispatchAddress || fromProf?.address || 'Factory').slice(0, 120),
      fromAddr2: String(resolvedFrom.city || fromProf?.city || '').slice(0, 120),
      fromPlace: String(resolvedFrom.city || fromProf?.city || 'Sivakasi').slice(0, 50),
      fromPincode: fromPin,
      actFromStateCode: fromStateCode,
      fromStateCode,
      toGstin,
      toTrdName: String(customer?.name || invoice.customer || 'Customer').slice(0, 100),
      toAddr1: String(invoice.customerAddress || customer?.address || 'Address').slice(0, 120),
      toAddr2: String(resolvedTo.city || customer?.city || '').slice(0, 120),
      toPlace: String(resolvedTo.city || customer?.city || invoice.state || 'City').slice(0, 50),
      toPincode: toPin,
      actToStateCode: toStateCode,
      toStateCode,
      transactionType: 1,
      otherValue: 0,
      totalValue: Number(parseFloat(invoice.subtotal || 0).toFixed(2)),
      cgstValue: Number(parseFloat(invoice.cgst || 0).toFixed(2)),
      sgstValue: Number(parseFloat(invoice.sgst || 0).toFixed(2)),
      igstValue: Number(parseFloat(invoice.igst || 0).toFixed(2)),
      cessValue: 0,
      cessNonAdvolValue: 0,
      totInvValue: Number(parseFloat(invoice.grand_total || 0).toFixed(2)),
      transporterId: transporterId.length === 15 ? transporterId : '',
      transporterName,
      transMode: '1',
      transDistance: String(transDist),
      vehicleNo: mode === 'PART_A' ? '' : cleanVehicle,
      vehicleType: 'R',
      itemList
    };
    if (!ewbPayload.vehicleNo) delete ewbPayload.vehicleNo;
    if (!ewbPayload.fromAddr2) delete ewbPayload.fromAddr2;
    if (!ewbPayload.toAddr2) delete ewbPayload.toAddr2;
    if (!ewbPayload.transporterId) delete ewbPayload.transporterId;
    if (!ewbPayload.transporterName) delete ewbPayload.transporterName;

    const genUrl = `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/generateewaybill?email=${encodeURIComponent(email)}`;
    const { response: genResp, data: genData } = await whitebooksRequest(genUrl, {
      method: 'POST',
      body: ewbPayload
    });
    const ewbNo = String(
      genData.ewayBillNo || genData.data?.ewayBillNo || genData.EwbNo || ''
    ).trim();

    if (!genResp.ok || genData.status_cd === '0' || genData.status_cd === 0 || !ewbNo) {
      const msg =
        genData.error?.message ||
        genData.status_desc ||
        genData.message ||
        'Whitebooks E-Way Bill generation failed.';
      return res.status(400).json({ error: msg, details: genData });
    }

    await prisma.$transaction(async (tx) => {
      const existingHistory = Array.isArray(invoice.ewayBillHistory)
        ? [...invoice.ewayBillHistory]
        : [];
      if (invoice.ewayBillNo && invoice.ewayBillNo !== ewbNo) {
        existingHistory.push({
          ewbNo: invoice.ewayBillNo,
          replacedAt: new Date().toISOString(),
          replacedBy: ewbNo,
          reason: 'Re-taken / Updated E-Way Bill'
        });
      }
      await tx.invoice.update({
        where: { id: invoice.id },
        data: { ewayBillNo: ewbNo, ewayBillHistory: existingHistory }
      });
      await writeAuditLog(tx, req, {
        module: 'Billing',
        action: 'EWAY_BILL',
        recordId: invoice.id,
        targetDate: invoice.date,
        summary: `Generated E-Way Bill ${ewbNo} (${mode}) for ${invoice.number}`,
        afterData: { invoiceNo: invoice.number, ewayBillNo: ewbNo, mode }
      });
    });

    res.json({
      ok: true,
      ewayBillNo: ewbNo,
      ewayBillDate: genData.ewayBillDate || genData.data?.ewayBillDate || null,
      validUpto: genData.validUpto || genData.data?.validUpto || null,
      raw: genData
    });
  } catch (err) {
    console.error('E-Way Bill Generation Error:', err.message);
    res.status(500).json({ error: err.message });
  }
});

// System Credentials Route (Admin Only)
app.get('/api/system-credentials', requireAdmin, async (req, res) => {
  try {
    res.json({
      WHITEBOOKS_USERNAME: process.env.WHITEBOOKS_USERNAME,
      WHITEBOOKS_PASSWORD: process.env.WHITEBOOKS_PASSWORD,
      WHITEBOOKS_GSTIN: process.env.WHITEBOOKS_GSTIN,
      WHITEBOOKS_CLIENT_ID: process.env.WHITEBOOKS_CLIENT_ID,
      WHITEBOOKS_EMAIL: process.env.WHITEBOOKS_EMAIL,
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Godowns Routes
function normalizeGodownName(rawName) {
  return String(rawName || '').trim().replace(/\s+/g, ' ');
}

function isProtectedGodownName(name) {
  return normalizeGodownName(name).toLowerCase() === 'factory ready stock';
}

app.get('/api/godowns', async (req, res) => {
  try {
    const activeOnly = String(req.query.active || '') === '1';
    const [godowns, ledgerRows, purchaseCounts, trfFromCounts, trfToCounts, dispFromCounts, dispToCounts, packCounts] = await Promise.all([
      prisma.godown.findMany({
        where: activeOnly ? { status: 'Active' } : undefined,
        orderBy: { name: 'asc' }
      }),
      prisma.stockLedger.groupBy({
        by: ['godownId'],
        where: { qty: { not: 0 } },
        _count: { _all: true },
        _sum: { qty: true }
      }),
      prisma.purchaseItem.groupBy({ by: ['godownId'], _count: { _all: true } }),
      prisma.stockTransferItem.groupBy({ by: ['fromGodownId'], _count: { _all: true } }),
      prisma.stockTransferItem.groupBy({ by: ['toGodownId'], _count: { _all: true } }),
      prisma.factoryDispatch.groupBy({ by: ['fromGodownId'], _count: { _all: true } }),
      prisma.factoryDispatch.groupBy({ by: ['toGodownId'], where: { toGodownId: { not: null } }, _count: { _all: true } }),
      prisma.packingEntry.groupBy({ by: ['targetGodownId'], where: { targetGodownId: { not: null } }, _count: { _all: true } })
    ]);

    const stockByGodown = new Map(
      ledgerRows.map((r) => [r.godownId, { lines: r._count._all || 0, qty: Number(r._sum.qty || 0) }])
    );
    const usedIds = new Set([
      ...purchaseCounts.map((r) => r.godownId),
      ...trfFromCounts.map((r) => r.fromGodownId),
      ...trfToCounts.map((r) => r.toGodownId),
      ...dispFromCounts.map((r) => r.fromGodownId),
      ...dispToCounts.map((r) => r.toGodownId),
      ...packCounts.map((r) => r.targetGodownId),
    ]);

    res.json(
      godowns.map((g) => {
        const stock = stockByGodown.get(g.id) || { lines: 0, qty: 0 };
        const isProtected = isProtectedGodownName(g.name);
        const hasHistory = usedIds.has(g.id) || stock.lines > 0 || stock.qty !== 0;
        return {
          ...g,
          stockLines: stock.lines,
          totalQty: stock.qty,
          isProtected,
          canDelete: !isProtected && !hasHistory
        };
      })
    );
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/godowns', async (req, res) => {
  try {
    const { id, name, status } = req.body || {};
    const parsedId = id ? parseInt(id, 10) : 0;
    const allowed = await canAccessModule(req, 'godowns', parsedId > 0 ? 'edit' : 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const cleanName = normalizeGodownName(name);
    if (!cleanName) {
      return res.status(400).json({ error: 'Godown name is required.' });
    }

    const duplicate = await prisma.godown.findFirst({
      where: {
        name: { equals: cleanName, mode: 'insensitive' },
        ...(parsedId > 0 ? { id: { not: parsedId } } : {})
      }
    });
    if (duplicate) {
      return res.status(400).json({ error: `Godown "${duplicate.name}" already exists.` });
    }

    const godown = await prisma.$transaction(async (tx) => {
      if (parsedId > 0) {
        const existing = await tx.godown.findUnique({ where: { id: parsedId } });
        if (!existing) {
          throw new Error('Godown not found.');
        }
        if (isProtectedGodownName(existing.name) && !isProtectedGodownName(cleanName)) {
          throw new Error('"Factory Ready Stock" is the system finished-goods godown and cannot be renamed.');
        }
        const nextStatus = status === 'Inactive' ? 'Inactive' : (status === 'Active' ? 'Active' : existing.status);
        const updated = await tx.godown.update({
          where: { id: parsedId },
          data: { name: cleanName, status: nextStatus }
        });
        await writeAuditLog(tx, req, {
          module: 'Godown',
          action: 'UPDATE',
          recordId: updated.id,
          summary: existing.name !== updated.name
            ? `Renamed godown "${existing.name}" to "${updated.name}"`
            : `Updated godown "${updated.name}"`,
          beforeData: { id: existing.id, name: existing.name, status: existing.status },
          afterData: { id: updated.id, name: updated.name, status: updated.status }
        });
        return updated;
      }

      const created = await tx.godown.create({
        data: { name: cleanName, status: status === 'Inactive' ? 'Inactive' : 'Active' }
      });
      await writeAuditLog(tx, req, {
        module: 'Godown',
        action: 'CREATE',
        recordId: created.id,
        summary: `Created godown "${created.name}"`,
        afterData: { id: created.id, name: created.name, status: created.status }
      });
      return created;
    });

    res.json(godown);
  } catch (err) {
    const code = err.message === 'Godown not found.' ? 404 : 400;
    res.status(code).json({ error: err.message });
  }
});

app.post('/api/godowns/:id/status', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'godowns', 'edit');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const godownId = parseInt(req.params.id, 10);
    const nextStatus = req.body?.status === 'Inactive' ? 'Inactive' : 'Active';

    const updated = await prisma.$transaction(async (tx) => {
      const existing = await tx.godown.findUnique({ where: { id: godownId } });
      if (!existing) throw new Error('Godown not found.');
      if (isProtectedGodownName(existing.name) && nextStatus === 'Inactive') {
        throw new Error('"Factory Ready Stock" cannot be deactivated.');
      }
      if (nextStatus === 'Inactive') {
        const stockAgg = await tx.stockLedger.aggregate({
          where: { godownId, qty: { not: 0 } },
          _sum: { qty: true },
          _count: { _all: true }
        });
        if ((stockAgg._count._all || 0) > 0) {
          throw new Error(`Cannot deactivate "${existing.name}" while it holds stock (${stockAgg._sum.qty || 0} qty). Transfer stock out first.`);
        }
      }
      if (existing.status === nextStatus) return existing;

      const saved = await tx.godown.update({
        where: { id: godownId },
        data: { status: nextStatus }
      });
      await writeAuditLog(tx, req, {
        module: 'Godown',
        action: 'UPDATE',
        recordId: saved.id,
        summary: `Marked godown "${saved.name}" as ${nextStatus}`,
        beforeData: { id: existing.id, name: existing.name, status: existing.status },
        afterData: { id: saved.id, name: saved.name, status: saved.status }
      });
      return saved;
    });

    res.json(updated);
  } catch (err) {
    const code = err.message === 'Godown not found.' ? 404 : 400;
    res.status(code).json({ error: err.message });
  }
});

app.delete('/api/godowns/:id', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'godowns', 'delete');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const godownId = parseInt(req.params.id, 10);
    await prisma.$transaction(async (tx) => {
      const existing = await tx.godown.findUnique({ where: { id: godownId } });
      if (!existing) throw new Error('Godown not found.');
      if (isProtectedGodownName(existing.name)) {
        throw new Error('"Factory Ready Stock" cannot be deleted.');
      }

      const [stockNonZero, purCount, trfFrom, trfTo, dispFrom, dispTo, packCount] = await Promise.all([
        tx.stockLedger.count({ where: { godownId, qty: { not: 0 } } }),
        tx.purchaseItem.count({ where: { godownId } }),
        tx.stockTransferItem.count({ where: { fromGodownId: godownId } }),
        tx.stockTransferItem.count({ where: { toGodownId: godownId } }),
        tx.factoryDispatch.count({ where: { fromGodownId: godownId } }),
        tx.factoryDispatch.count({ where: { toGodownId: godownId } }),
        tx.packingEntry.count({ where: { targetGodownId: godownId } })
      ]);
      if (stockNonZero + purCount + trfFrom + trfTo + dispFrom + dispTo + packCount > 0) {
        throw new Error(`Cannot delete "${existing.name}" because it has stock or transaction history. Deactivate it instead.`);
      }

      await tx.stockLedger.deleteMany({ where: { godownId } });
      await tx.godown.delete({ where: { id: godownId } });
      await writeAuditLog(tx, req, {
        module: 'Godown',
        action: 'DELETE',
        recordId: existing.id,
        summary: `Deleted unused godown "${existing.name}"`,
        beforeData: { id: existing.id, name: existing.name, status: existing.status }
      });
    });

    res.json({ ok: true });
  } catch (err) {
    const code = err.message === 'Godown not found.' ? 404 : 400;
    res.status(code).json({ error: err.message });
  }
});

// Transporters Routes
app.get('/api/transporters', async (req, res) => {
  try {
    const transporters = await prisma.transporter.findMany({ orderBy: { name: 'asc' } });
    res.json(transporters);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/transporters', async (req, res) => {
  const { id, gstin, name, address, city, district, state, pincode, status } = req.body;
  const parsedId = id ? parseInt(id, 10) : 0;
  const cleanGstin = String(gstin || '').trim().toUpperCase();
  const cleanName = String(name || '').trim().replace(/\s+/g, ' ');
  const currentStatus = status === 'Inactive' ? 'Inactive' : 'Active';
  try {
    const allowed = await canAccessModule(req, 'transporters', parsedId > 0 ? 'edit' : 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    if (!cleanGstin || !cleanName) {
      return res.status(400).json({ error: 'Transporter Name and GSTIN are required.' });
    }

    const dup = await prisma.transporter.findFirst({
      where: {
        gstin: { equals: cleanGstin, mode: 'insensitive' },
        ...(parsedId > 0 ? { id: { not: parsedId } } : {})
      }
    });
    if (dup) {
      return res.status(400).json({ error: `Transporter with GSTIN "${cleanGstin}" already exists (${dup.name}).` });
    }

    const transporter = await prisma.$transaction(async (tx) => {
      const dataPayload = {
        gstin: cleanGstin,
        name: cleanName,
        address: address ? String(address).trim() : null,
        city: city ? String(city).trim() : null,
        district: district ? String(district).trim() : null,
        state: state ? String(state).trim() : null,
        pincode: pincode ? String(pincode).trim() : null,
        status: currentStatus
      };

      if (parsedId > 0) {
        const existing = await tx.transporter.findUnique({ where: { id: parsedId } });
        if (!existing) throw new Error('Transporter not found.');
        const updated = await tx.transporter.update({
          where: { id: parsedId },
          data: dataPayload
        });
        await writeAuditLog(tx, req, {
          module: 'Transporter',
          action: 'UPDATE',
          recordId: updated.id,
          summary: `Updated transporter "${updated.name}" (${updated.gstin})`,
          beforeData: { id: existing.id, name: existing.name, gstin: existing.gstin, status: existing.status },
          afterData: { id: updated.id, name: updated.name, gstin: updated.gstin, status: updated.status }
        });
        return updated;
      }

      const created = await tx.transporter.create({ data: dataPayload });
      await writeAuditLog(tx, req, {
        module: 'Transporter',
        action: 'CREATE',
        recordId: created.id,
        summary: `Created transporter "${created.name}" (${created.gstin})`,
        afterData: { id: created.id, name: created.name, gstin: created.gstin, status: created.status }
      });
      return created;
    });
    res.json(transporter);
  } catch (err) {
    const code = err.message === 'Transporter not found.' ? 404 : 400;
    res.status(code).json({ error: err.message });
  }
});

// Purchases Routes
function getPurchaseLineNetCost(item) {
  const gross = parseFloat(item?.amount || 0);
  const disc = parseFloat(item?.discount || 0);
  return Math.max(0, Number((gross - disc).toFixed(2)));
}

app.post('/api/purchases', async (req, res) => {
  const { id, number, date, supplier, supplierAddress, billNo, qty, subtotal, tax, cgst, sgst, igst, discount, roundOff, value, items, status, companyProfileId, itcPoolTag } = req.body;
  const cleanRoundOff = Number(parseFloat(roundOff || 0).toFixed(2)) || 0;
  const currentStatus = status || 'Active';
  const parsedId = id ? parseInt(id, 10) : 0;
  const cleanSupplier = String(supplier || '').trim();
  const cleanBillNo = String(billNo || '').trim();
  try {
    const allowed = await canAccessModule(req, 'purchase', parsedId > 0 ? 'edit' : 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    if (!cleanSupplier) {
      return res.status(400).json({ error: 'Supplier name is required.' });
    }
    if (!Array.isArray(items) || items.length === 0) {
      return res.status(400).json({ error: 'At least one raw material item is required.' });
    }

    if (cleanBillNo) {
      const dupBill = await prisma.purchase.findFirst({
        where: {
          supplier: { equals: cleanSupplier, mode: 'insensitive' },
          billNo: { equals: cleanBillNo, mode: 'insensitive' },
          status: 'Active',
          ...(parsedId > 0 ? { id: { not: parsedId } } : {})
        }
      });
      if (dupBill) {
        return res.status(400).json({
          error: `Bill "${cleanBillNo}" from "${dupBill.supplier}" is already recorded (${dupBill.number}).`
        });
      }
    }

    const result = await prisma.$transaction(async (tx) => {
      let existingBefore = null;
      // 1. If updating, reverse old stock first (with negative-stock guard)
      if (parsedId > 0) {
        const oldPurchase = await tx.purchase.findUnique({
          where: { id: parsedId },
          include: { items: true }
        });
        if (!oldPurchase) {
          throw new Error('Purchase record not found.');
        }
        if (oldPurchase.inwardTripId != null) {
          throw new Error(`Cannot edit ${oldPurchase.number}: it is linked to an Inward Trip. Reverse the trip first.`);
        }
        existingBefore = {
          id: oldPurchase.id,
          number: oldPurchase.number,
          supplier: oldPurchase.supplier,
          billNo: oldPurchase.billNo,
          qty: oldPurchase.qty,
          value: Number(oldPurchase.value || 0),
          status: oldPurchase.status
        };

        if (oldPurchase.status === 'Active') {
          for (const oldItem of oldPurchase.items) {
            const stock = await tx.stockLedger.findUnique({
              where: { godownId_product: { godownId: oldItem.godownId, product: oldItem.product } }
            });
            if (!stock || stock.qty < oldItem.qty) {
              throw new Error(
                `Cannot edit ${oldPurchase.number}: "${oldItem.product}" only has ${stock?.qty || 0} left in stock (need ${oldItem.qty} to reverse).`
              );
            }
            const newQty = roundQty(stock.qty - oldItem.qty);
            const oldNetCost = getPurchaseLineNetCost(oldItem);
            const newValue = Math.max(0, parseFloat(stock.value) - oldNetCost);
            await tx.stockLedger.update({
              where: { id: stock.id },
              data: {
                qty: newQty,
                value: newValue,
                avgRate: newQty > 0 ? newValue / newQty : 0
              }
            });
          }
        }
        // Delete old items
        await tx.purchaseItem.deleteMany({ where: { purchaseId: parsedId } });
      }

      // 2. Create or Update Purchase with collision-proof sequential number
      const purchase = parsedId > 0
        ? await tx.purchase.update({
            where: { id: parsedId },
            data: {
              date: new Date(date),
              supplier: cleanSupplier,
              supplierAddress: supplierAddress ? String(supplierAddress).trim() : null,
              billNo: cleanBillNo,
              qty,
              subtotal,
              tax,
              cgst: cgst || 0,
              sgst: sgst || 0,
              igst: igst || 0,
              discount,
              roundOff: cleanRoundOff,
              value,
              status: currentStatus,
              companyProfileId: companyProfileId ? parseInt(companyProfileId, 10) : null,
              itcPoolTag: itcPoolTag || null
            }
          })
        : await (async () => {
            const placeholder = `PUR-TMP-${Date.now()}-${Math.floor(Math.random() * 1000)}`;
            const created = await tx.purchase.create({
              data: {
                number: placeholder,
                date: new Date(date),
                supplier: cleanSupplier,
                supplierAddress: supplierAddress ? String(supplierAddress).trim() : null,
                billNo: cleanBillNo,
                qty,
                subtotal,
                tax,
                cgst: cgst || 0,
                sgst: sgst || 0,
                igst: igst || 0,
                discount,
                roundOff: cleanRoundOff,
                value,
                status: currentStatus,
                companyProfileId: companyProfileId ? parseInt(companyProfileId, 10) : null,
                itcPoolTag: itcPoolTag || null
              }
            });
            const seqNumber = `PUR-${String(created.id).padStart(4, '0')}`;
            return tx.purchase.update({
              where: { id: created.id },
              data: { number: seqNumber }
            });
          })();

      // 3. Insert new items
      await tx.purchaseItem.createMany({
        data: items.map(item => ({
          purchaseId: purchase.id,
          godownId: item.godownId,
          productId: item.productId || null,
          product: item.product,
          packs: item.packs || 0,
          pack_unit: item.pack_unit || null,
          pricing_unit: item.pricing_unit || null,
          qty: item.qty,
          rate: item.rate,
          amount: item.amount,
          discount: item.discount || 0,
          // 0% is a real rate; only a missing rate falls back to 18.
          tax_rate: Number.isFinite(parseFloat(item.tax_rate)) ? parseFloat(item.tax_rate) : 18,
          tax_amt: item.tax_amt || 0,
          net_amount: item.net_amount || item.amount
        }))
      });

      // 4. If Active, increment stock ledger using post-discount net cost
      if (currentStatus === 'Active') {
        for (const item of items) {
          const netCost = getPurchaseLineNetCost(item);
          const existingStock = await tx.stockLedger.findUnique({
            where: { godownId_product: { godownId: item.godownId, product: item.product } }
          });

          if (existingStock) {
            const newQty = roundQty(existingStock.qty + item.qty);
            const newValue = parseFloat(existingStock.value) + netCost;
            const newAvgRate = newQty > 0 ? newValue / newQty : 0;
            await tx.stockLedger.update({
              where: { id: existingStock.id },
              data: { qty: newQty, value: newValue, avgRate: newAvgRate }
            });
          } else {
            await tx.stockLedger.create({
              data: {
                godownId: item.godownId,
                productId: item.productId || null,
                product: item.product,
                qty: item.qty,
                value: netCost,
                avgRate: item.qty > 0 ? netCost / item.qty : item.rate
              }
            });
          }
        }
      }

      await writeAuditLog(tx, req, {
        module: 'Purchase',
        action: parsedId > 0 ? 'UPDATE' : 'CREATE',
        recordId: purchase.id,
        targetDate: date,
        summary: `${parsedId > 0 ? 'Updated' : 'Recorded'} purchase ${purchase.number} from ${cleanSupplier} (${qty} qty, ₹${Number(value || 0).toFixed(2)})`,
        beforeData: existingBefore,
        afterData: {
          id: purchase.id,
          number: purchase.number,
          supplier: cleanSupplier,
          billNo: cleanBillNo,
          qty,
          value: Number(value || 0),
          status: currentStatus
        }
      });

      return await tx.purchase.findUnique({ where: { id: purchase.id }, include: { items: true } });
    });
    res.json(result);
  } catch (err) {
    const code = err.message === 'Purchase record not found.' ? 404 : 400;
    res.status(code).json({ error: err.message });
  }
});

app.post('/api/purchases/:id/status', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'purchase', 'edit');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    const { status } = req.body;
    const nextStatus = status === 'Inactive' ? 'Inactive' : 'Active';
    const result = await prisma.$transaction(async (tx) => {
      const purchase = await tx.purchase.findUnique({
        where: { id: parseInt(req.params.id, 10) },
        include: { items: true }
      });

      if (!purchase) throw new Error('Purchase record not found.');
      if (purchase.inwardTripId != null) {
        throw new Error(`Cannot change status of ${purchase.number}: it is linked to an Inward Trip. Reverse the trip first.`);
      }
      if (purchase.status === nextStatus) return purchase;

      for (const item of purchase.items) {
        const stock = await tx.stockLedger.findUnique({
          where: { godownId_product: { godownId: item.godownId, product: item.product } }
        });

        const netCost = getPurchaseLineNetCost(item);
        if (nextStatus === 'Inactive') {
          if (!stock || stock.qty < item.qty) {
            throw new Error(
              `Cannot disable ${purchase.number}: "${item.product}" only has ${stock?.qty || 0} left in stock (need ${item.qty} to reverse).`
            );
          }
          const newQty = roundQty(stock.qty - item.qty);
          const newValue = Math.max(0, parseFloat(stock.value) - netCost);
          await tx.stockLedger.update({
            where: { id: stock.id },
            data: {
              qty: newQty,
              value: newValue,
              avgRate: newQty > 0 ? newValue / newQty : 0
            }
          });
        } else if (stock) {
          const newQty = roundQty(stock.qty + item.qty);
          const newValue = parseFloat(stock.value) + netCost;
          await tx.stockLedger.update({
            where: { id: stock.id },
            data: {
              qty: newQty,
              value: newValue,
              avgRate: newQty > 0 ? newValue / newQty : 0
            }
          });
        } else {
          await tx.stockLedger.create({
            data: {
              godownId: item.godownId,
              productId: item.productId || null,
              product: item.product,
              qty: item.qty,
              value: netCost,
              avgRate: item.qty > 0 ? netCost / item.qty : item.rate
            }
          });
        }
      }

      const updated = await tx.purchase.update({
        where: { id: purchase.id },
        data: { status: nextStatus }
      });

      await writeAuditLog(tx, req, {
        module: 'Purchase',
        action: 'UPDATE',
        recordId: purchase.id,
        targetDate: purchase.date,
        summary: `Marked purchase ${purchase.number} (${purchase.supplier}) as ${nextStatus}`,
        beforeData: { id: purchase.id, number: purchase.number, status: purchase.status },
        afterData: { id: updated.id, number: updated.number, status: nextStatus }
      });

      return updated;
    });
    res.json(result);
  } catch (err) {
    const code = err.message === 'Purchase record not found.' ? 404 : 400;
    res.status(code).json({ error: err.message });
  }
});

// Inward Trip Routes (Combined Vehicle Rent & Unloading -> Landed Cost)
app.get('/api/inward-trips', async (req, res) => {
  try {
    const allowed =
      (await canAccessModule(req, 'purchase', 'view')) ||
      (await canAccessModule(req, 'reports', 'view'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const trips = await prisma.inwardTrip.findMany({
      orderBy: [{ date: 'desc' }, { id: 'desc' }],
      include: {
        vehicle: true,
        purchases: {
          select: { id: true, number: true, supplier: true, billNo: true, date: true, value: true }
        },
        transfers: {
          select: {
            id: true,
            number: true,
            date: true,
            qty: true,
            items: { include: { fromGodown: true, toGodown: true } }
          }
        },
        allocations: true
      }
    });
    res.json(trips);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Lines of the chosen purchases and transfers, and where their freight should go.
async function planInwardTrip(db, linkedPurchases, linkedTransfers, totalCharge) {
  const entries = [
    ...linkedPurchases.flatMap((p) =>
      p.items.map((item) => ({
        purchaseId: p.id,
        transferId: null,
        number: p.number,
        godownId: item.godownId,
        productId: item.productId || null,
        product: item.product,
        qty: item.qty,
        netCost: getPurchaseLineNetCost(item),
        since: p.createdAt
      }))
    ),
    ...linkedTransfers.flatMap((t) =>
      t.items.map((item) => ({
        purchaseId: null,
        transferId: t.id,
        number: t.number,
        godownId: item.toGodownId,
        productId: item.productId || null,
        product: item.product,
        qty: item.qty,
        netCost: Number(item.value || 0),
        since: t.createdAt
      }))
    )
  ];
  const products = [...new Set(entries.map((e) => e.product))];
  const stock = await db.stockLedger.findMany({ where: { product: { in: products } } });
  const moveItems = await db.stockTransferItem.findMany({
    where: { product: { in: products } },
    include: { transfer: { select: { number: true, createdAt: true } } }
  });
  const moves = moveItems.map((m) => ({
    id: m.id,
    fromGodownId: m.fromGodownId,
    toGodownId: m.toGodownId,
    product: m.product,
    qty: m.qty,
    createdAt: m.transfer.createdAt,
    number: m.transfer.number
  }));
  const plan = planTripFreight({ entries, totalCharge, stock, moves });
  return { entries, plan, stock };
}

app.post('/api/inward-trips/preview', async (req, res) => {
  const { vehicleRent, unloadingCharge, purchaseIds, transferIds } = req.body || {};
  try {
    if (!(await canAccessModule(req, 'purchase', 'add'))) return res.status(403).json({ error: 'Access denied.' });
    const toIds = (list) => (Array.isArray(list) ? [...new Set(list.map((id) => parseInt(id, 10)).filter((id) => id > 0))] : []);
    const totalCharge = roundMoney(Math.max(0, parseFloat(vehicleRent || 0) || 0) + Math.max(0, parseFloat(unloadingCharge || 0) || 0));
    const include = { items: true };
    const purchases = await prisma.purchase.findMany({ where: { id: { in: toIds(purchaseIds) } }, include });
    const transfers = await prisma.stockTransfer.findMany({ where: { id: { in: toIds(transferIds) } }, include });
    const { entries, plan, stock } = await planInwardTrip(prisma, purchases, transfers, totalCharge);
    const godowns = new Map((await prisma.godown.findMany()).map((g) => [g.id, g.name]));
    const added = new Map();
    for (const [i, line] of plan.entries()) {
      for (const part of line.parts) {
        const key = `${part.godownId}|${entries[i].product}`;
        added.set(key, roundMoney((added.get(key) || 0) + part.added));
      }
    }
    const lines = plan.map((line, i) => ({
      number: entries[i].number,
      product: entries[i].product,
      share: line.share,
      notAdded: line.notAdded,
      notAddedQty: line.notAddedQty,
      parts: line.parts.map((part) => {
        const row = stock.find((s) => s.godownId === part.godownId && s.product === entries[i].product);
        const rate = Number(row.value) / row.qty;
        return {
          godownName: godowns.get(part.godownId) || '',
          qty: part.qty,
          added: part.added,
          movedBy: part.via,
          rateBefore: roundMoney(rate),
          rateAfter: roundMoney(rate + added.get(`${part.godownId}|${entries[i].product}`) / row.qty)
        };
      })
    }));
    const notAdded = roundMoney(lines.reduce((sum, l) => sum + l.notAdded, 0));
    res.json({ lines, totalCharge, notAdded, added: lines.length ? roundMoney(totalCharge - notAdded) : 0 });
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

app.post('/api/inward-trips', async (req, res) => {
  const { date, vehicleId, vehicleLabel, driverName, vehicleRent, unloadingCharge, remarks, purchaseIds, transferIds } = req.body || {};
  try {
    const allowed = await canAccessModule(req, 'purchase', 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const rent = Math.max(0, Number(parseFloat(vehicleRent || 0).toFixed(2)) || 0);
    const unload = Math.max(0, Number(parseFloat(unloadingCharge || 0).toFixed(2)) || 0);
    const totalCharge = Number((rent + unload).toFixed(2));
    if (totalCharge <= 0) {
      return res.status(400).json({ error: 'Enter Vehicle Rent or Unloading Charge greater than 0.' });
    }

    const cleanPurchaseIds = Array.isArray(purchaseIds)
      ? [...new Set(purchaseIds.map((id) => parseInt(id, 10)).filter((id) => id > 0))]
      : [];
    const cleanTransferIds = Array.isArray(transferIds)
      ? [...new Set(transferIds.map((id) => parseInt(id, 10)).filter((id) => id > 0))]
      : [];

    const result = await prisma.$transaction(async (tx) => {
      let resolvedLabel = vehicleLabel ? String(vehicleLabel).trim() : null;
      const parsedVehicleId = vehicleId ? parseInt(vehicleId, 10) : null;
      if (parsedVehicleId) {
        const veh = await tx.vehicle.findUnique({ where: { id: parsedVehicleId } });
        if (veh && !resolvedLabel) resolvedLabel = veh.no;
      }

      const linkedPurchases = cleanPurchaseIds.length > 0
        ? await tx.purchase.findMany({
            where: { id: { in: cleanPurchaseIds } },
            include: { items: true }
          })
        : [];

      if (linkedPurchases.length !== cleanPurchaseIds.length) {
        throw new Error('One or more selected purchases were not found.');
      }
      for (const p of linkedPurchases) {
        if (p.status !== 'Active') {
          throw new Error(`Purchase ${p.number} is Inactive and cannot be linked to an Inward Trip.`);
        }
        if (p.inwardTripId != null) {
          throw new Error(`Purchase ${p.number} is already linked to another Inward Trip.`);
        }
      }

      const linkedTransfers = cleanTransferIds.length > 0
        ? await tx.stockTransfer.findMany({
            where: { id: { in: cleanTransferIds } },
            include: { items: true }
          })
        : [];
      if (linkedTransfers.length !== cleanTransferIds.length) {
        throw new Error('One or more selected stock transfers were not found.');
      }
      for (const t of linkedTransfers) {
        if (t.inwardTripId != null) {
          throw new Error(`Stock Transfer ${t.number} is already linked to another Inward Trip.`);
        }
      }

      const placeholder = `TRIP-TMP-${Date.now()}-${Math.floor(Math.random() * 1000)}`;
      const created = await tx.inwardTrip.create({
        data: {
          number: placeholder,
          date: date ? new Date(date) : new Date(),
          vehicleId: parsedVehicleId,
          vehicleLabel: resolvedLabel,
          driverName: driverName ? String(driverName).trim() : null,
          vehicleRent: rent,
          unloadingCharge: unload,
          totalCharge,
          remarks: remarks ? String(remarks).trim() : null
        }
      });
      const seqNumber = `TRIP-${String(created.id).padStart(4, '0')}`;
      const trip = await tx.inwardTrip.update({
        where: { id: created.id },
        data: { number: seqNumber }
      });

      const { entries, plan } = await planInwardTrip(tx, linkedPurchases, linkedTransfers, totalCharge);

      const allocationsToCreate = [];
      for (const [i, line] of plan.entries()) {
        const entry = entries[i];
        for (const part of line.parts) {
          if (part.added <= 0) continue;
          const stock = await tx.stockLedger.findUnique({
            where: { godownId_product: { godownId: part.godownId, product: entry.product } }
          });
          const newValue = roundMoney(parseFloat(stock.value) + part.added);
          await tx.stockLedger.update({
            where: { id: stock.id },
            data: { value: newValue, avgRate: newValue / stock.qty }
          });
          allocationsToCreate.push({
            tripId: trip.id,
            purchaseId: entry.purchaseId,
            transferId: entry.transferId,
            godownId: part.godownId,
            productId: entry.productId,
            product: entry.product,
            allocatedValue: part.added
          });
        }
      }

      if (allocationsToCreate.length > 0) {
        await tx.inwardTripAllocation.createMany({ data: allocationsToCreate });
      }
      if (cleanPurchaseIds.length > 0) {
        await tx.purchase.updateMany({
          where: { id: { in: cleanPurchaseIds } },
          data: { inwardTripId: trip.id }
        });
      }
      if (cleanTransferIds.length > 0) {
        await tx.stockTransfer.updateMany({
          where: { id: { in: cleanTransferIds } },
          data: { inwardTripId: trip.id }
        });
      }

      await writeAuditLog(tx, req, {
        module: 'InwardTrip',
        action: 'CREATE',
        recordId: trip.id,
        targetDate: date,
        summary: `Recorded ${trip.number} (${resolvedLabel || 'Vehicle'}, ₹${totalCharge.toFixed(2)}) linked to ${cleanPurchaseIds.length} purchase(s) & ${cleanTransferIds.length} transfer(s)`,
        afterData: {
          id: trip.id,
          number: trip.number,
          vehicleRent: rent,
          unloadingCharge: unload,
          totalCharge,
          purchaseIds: cleanPurchaseIds,
          transferIds: cleanTransferIds
        }
      });

      return tx.inwardTrip.findUnique({
        where: { id: trip.id },
        include: {
          vehicle: true,
          purchases: {
            select: { id: true, number: true, supplier: true, billNo: true, date: true, value: true }
          },
          transfers: {
            select: {
              id: true,
              number: true,
              date: true,
              qty: true,
              items: { include: { fromGodown: true, toGodown: true } }
            }
          },
          allocations: true
        }
      });
    });

    res.json(result);
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

app.delete('/api/inward-trips/:id', async (req, res) => {
  try {
    const allowed =
      (await canAccessModule(req, 'purchase', 'delete')) ||
      (await canAccessModule(req, 'purchase', 'edit'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const tripId = parseInt(req.params.id, 10);
    await prisma.$transaction(async (tx) => {
      const trip = await tx.inwardTrip.findUnique({
        where: { id: tripId },
        include: { allocations: true, purchases: { select: { id: true, number: true } } }
      });
      if (!trip) throw new Error('Inward Trip not found.');

      for (const alloc of trip.allocations) {
        const stock = await tx.stockLedger.findUnique({
          where: { godownId_product: { godownId: alloc.godownId, product: alloc.product } }
        });
        if (stock) {
          const newValue = Math.max(0, Number((parseFloat(stock.value) - parseFloat(alloc.allocatedValue)).toFixed(2)));
          const newAvgRate = stock.qty > 0 ? newValue / stock.qty : 0;
          await tx.stockLedger.update({
            where: { id: stock.id },
            data: { value: newValue, avgRate: newAvgRate }
          });
        }
      }

      await tx.purchase.updateMany({
        where: { inwardTripId: tripId },
        data: { inwardTripId: null }
      });
      await tx.stockTransfer.updateMany({
        where: { inwardTripId: tripId },
        data: { inwardTripId: null }
      });
      await tx.inwardTrip.delete({ where: { id: tripId } });

      await writeAuditLog(tx, req, {
        module: 'InwardTrip',
        action: 'DELETE',
        recordId: trip.id,
        targetDate: trip.date,
        summary: `Reversed ${trip.number} (₹${Number(trip.totalCharge || 0).toFixed(2)} removed from Stock Ledger)`,
        beforeData: {
          id: trip.id,
          number: trip.number,
          totalCharge: Number(trip.totalCharge || 0),
          purchaseNumbers: trip.purchases.map((p) => p.number)
        }
      });
    });

    res.json({ ok: true });
  } catch (err) {
    const code = err.message === 'Inward Trip not found.' ? 404 : 400;
    res.status(code).json({ error: err.message });
  }
});

// Factory Expenses & Monthly Overall P&L Routes
app.get('/api/expenses', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const allowed =
      (await canAccessModule(req, 'reports', 'view')) ||
      (await canAccessModule(req, 'payroll', 'view'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const now = new Date();
    const rawMonth = String(req.query.month || '').trim();
    const match = /^(\d{4})-(\d{2})$/.exec(rawMonth);
    const year = match ? parseInt(match[1], 10) : now.getUTCFullYear();
    const monthIdx = match ? parseInt(match[2], 10) - 1 : now.getUTCMonth();
    const monthStart = new Date(Date.UTC(year, monthIdx, 1, 0, 0, 0));
    const monthEnd = new Date(Date.UTC(year, monthIdx + 1, 1, 0, 0, 0));
    const monthKey = `${year}-${String(monthIdx + 1).padStart(2, '0')}`;

    const categoryFilter = String(req.query.category || '').trim();

    const [
      expenses,
      allMonthExpenses,
      purchasesAgg,
      inwardTripAgg,
      transfersAgg,
      payrolls,
      invoicesAgg,
      dispatchEstimateAgg,
      packingAgg
    ] = await Promise.all([
      prisma.factoryExpense.findMany({
        where: {
          date: { gte: monthStart, lt: monthEnd },
          ...(categoryFilter && categoryFilter !== 'All' ? { category: categoryFilter } : {})
        },
        include: { vehicle: true },
        orderBy: [{ date: 'desc' }, { id: 'desc' }]
      }),
      prisma.factoryExpense.findMany({
        where: { date: { gte: monthStart, lt: monthEnd } }
      }),
      prisma.purchase.aggregate({
        where: { status: 'Active', date: { gte: monthStart, lt: monthEnd } },
        _sum: { value: true }
      }),
      prisma.inwardTrip.aggregate({
        where: { date: { gte: monthStart, lt: monthEnd } },
        _sum: { totalCharge: true }
      }),
      prisma.stockTransfer.aggregate({
        where: { date: { gte: monthStart, lt: monthEnd } },
        _sum: { freightCharge: true, unloadingCharge: true }
      }),
      prisma.payroll.findMany({
        where: { month: { startsWith: monthKey } },
        include: { employee: { select: { paymentType: true } } }
      }),
      prisma.invoice.aggregate({
        where: {
          isMonthEndConsolidation: false,
          settlementMode: 'FULL',
          date: { gte: monthStart, lt: monthEnd }
        },
        _sum: { grand_total: true }
      }),
      prisma.factoryDispatch.aggregate({
        where: {
          destinationType: 'TRANSPORTER',
          date: { gte: monthStart, lt: monthEnd }
        },
        _sum: { estimateTotal: true }
      }),
      prisma.packingEntry.aggregate({
        where: {
          entryType: 'MASTER_CARTON',
          date: { gte: monthStart, lt: monthEnd }
        },
        _sum: { masterCartonsSealed: true }
      })
    ]);

    const byCategory = {};
    let totalIndirectExpenses = 0;
    for (const exp of allMonthExpenses) {
      const amt = Number(exp.amount || 0);
      totalIndirectExpenses += amt;
      byCategory[exp.category] = Number(((byCategory[exp.category] || 0) + amt).toFixed(2));
    }
    totalIndirectExpenses = Number(totalIndirectExpenses.toFixed(2));

    let payrollContractual = 0;
    let payrollMonthly = 0;
    for (const pay of payrolls) {
      const net = Number(pay.netSalary || 0);
      if (String(pay.paymentType || pay.employee?.paymentType || '').toLowerCase() === 'monthly') {
        payrollMonthly += net;
      } else {
        payrollContractual += net;
      }
    }
    payrollContractual = Number(payrollContractual.toFixed(2));
    payrollMonthly = Number(payrollMonthly.toFixed(2));

    const purchasesTotal = Number(purchasesAgg._sum.value || 0);
    const inwardTripFreight = Number(inwardTripAgg._sum.totalCharge || 0);
    const transferFreight = Number(
      (Number(transfersAgg._sum.freightCharge || 0) + Number(transfersAgg._sum.unloadingCharge || 0)).toFixed(2)
    );
    const gstBilledTotal = Number(invoicesAgg._sum.grand_total || 0);
    const totalSales = Number(dispatchEstimateAgg._sum.estimateTotal || 0);
    const casesPacked = Number(packingAgg._sum.masterCartonsSealed || 0);

    const totalCost = Number(
      (purchasesTotal + inwardTripFreight + transferFreight + payrollContractual + payrollMonthly + totalIndirectExpenses).toFixed(2)
    );
    const totalOverheads = Number((payrollMonthly + totalIndirectExpenses).toFixed(2));
    const overheadPerCase = casesPacked > 0 ? Number((totalOverheads / casesPacked).toFixed(2)) : 0;
    const netMargin = Number((totalSales - totalCost).toFixed(2));

    res.json({
      month: monthKey,
      expenses,
      summary: {
        purchasesTotal,
        inwardTripFreight,
        transferFreight,
        payrollContractual,
        payrollMonthly,
        totalIndirectExpenses,
        indirectExpensesByCategory: byCategory,
        totalOverheads,
        casesPacked,
        overheadPerCase,
        totalSales,
        gstBilledTotal,
        totalCost,
        netMargin
      }
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/expenses', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const {
      id,
      date,
      category,
      amount,
      paymentMode,
      paidTo,
      vehicleId,
      vehicleLabel,
      driverName,
      litres,
      odometerKm,
      tripPurpose,
      notes
    } = req.body || {};

    const parsedId = id ? parseInt(id, 10) : 0;
    const allowed =
      (await canAccessModule(req, 'reports', parsedId > 0 ? 'edit' : 'add')) ||
      (await canAccessModule(req, 'payroll', parsedId > 0 ? 'edit' : 'add'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const cleanCategory = String(category || '').trim();
    const cleanAmount = Number(parseFloat(amount || 0).toFixed(2)) || 0;
    if (!cleanCategory) {
      return res.status(400).json({ error: 'Expense category is required.' });
    }
    if (cleanAmount <= 0) {
      return res.status(400).json({ error: 'Amount must be greater than 0.' });
    }

    const saved = await prisma.$transaction(async (tx) => {
      const parsedVehId = vehicleId ? parseInt(vehicleId, 10) : null;
      let resolvedVehLabel = vehicleLabel ? String(vehicleLabel).trim() : null;
      if (parsedVehId && !resolvedVehLabel) {
        const veh = await tx.vehicle.findUnique({ where: { id: parsedVehId } });
        if (veh) resolvedVehLabel = veh.no;
      }

      const dataPayload = {
        date: date ? new Date(date) : new Date(),
        category: cleanCategory,
        amount: cleanAmount,
        paymentMode: String(paymentMode || 'Cash').trim() || 'Cash',
        paidTo: paidTo ? String(paidTo).trim() : null,
        vehicleId: parsedVehId,
        vehicleLabel: resolvedVehLabel,
        driverName: driverName ? String(driverName).trim() : null,
        litres: litres != null && String(litres).trim() !== '' ? Number(parseFloat(litres).toFixed(2)) : null,
        odometerKm: odometerKm != null && String(odometerKm).trim() !== '' ? parseInt(odometerKm, 10) : null,
        tripPurpose: tripPurpose ? String(tripPurpose).trim() : null,
        notes: notes ? String(notes).trim() : null,
        createdBy: String(req.user?.username || 'admin')
      };

      if (parsedId > 0) {
        const existing = await tx.factoryExpense.findUnique({ where: { id: parsedId } });
        if (!existing) throw new Error('Expense record not found.');
        const updated = await tx.factoryExpense.update({
          where: { id: parsedId },
          data: dataPayload,
          include: { vehicle: true }
        });
        await writeAuditLog(tx, req, {
          module: 'Expense',
          action: 'UPDATE',
          recordId: updated.id,
          targetDate: date,
          summary: `Updated ${updated.number} (${cleanCategory}: ₹${cleanAmount.toFixed(2)})`,
          beforeData: { id: existing.id, number: existing.number, category: existing.category, amount: Number(existing.amount || 0) },
          afterData: { id: updated.id, number: updated.number, category: updated.category, amount: cleanAmount }
        });
        return updated;
      }

      const placeholder = `EXP-TMP-${Date.now()}-${Math.floor(Math.random() * 1000)}`;
      const created = await tx.factoryExpense.create({
        data: { number: placeholder, ...dataPayload }
      });
      const seqNumber = `EXP-${String(created.id).padStart(4, '0')}`;
      const finalRow = await tx.factoryExpense.update({
        where: { id: created.id },
        data: { number: seqNumber },
        include: { vehicle: true }
      });
      await writeAuditLog(tx, req, {
        module: 'Expense',
        action: 'CREATE',
        recordId: finalRow.id,
        targetDate: date,
        summary: `Recorded ${finalRow.number} (${cleanCategory}: ₹${cleanAmount.toFixed(2)})`,
        afterData: { id: finalRow.id, number: finalRow.number, category: cleanCategory, amount: cleanAmount }
      });
      return finalRow;
    });

    res.json(saved);
  } catch (err) {
    const code = err.message === 'Expense record not found.' ? 404 : 400;
    res.status(code).json({ error: err.message });
  }
});

app.delete('/api/expenses/:id', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const allowed =
      (await canAccessModule(req, 'reports', 'delete')) ||
      (await canAccessModule(req, 'payroll', 'delete')) ||
      (await canAccessModule(req, 'reports', 'edit'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const expId = parseInt(req.params.id, 10);
    await prisma.$transaction(async (tx) => {
      const existing = await tx.factoryExpense.findUnique({ where: { id: expId } });
      if (!existing) throw new Error('Expense record not found.');
      await tx.factoryExpense.delete({ where: { id: expId } });
      await writeAuditLog(tx, req, {
        module: 'Expense',
        action: 'DELETE',
        recordId: existing.id,
        targetDate: existing.date,
        summary: `Deleted expense ${existing.number} (${existing.category}: ₹${Number(existing.amount || 0).toFixed(2)})`,
        beforeData: { id: existing.id, number: existing.number, category: existing.category, amount: Number(existing.amount || 0) }
      });
    });

    res.json({ ok: true });
  } catch (err) {
    const code = err.message === 'Expense record not found.' ? 404 : 400;
    res.status(code).json({ error: err.message });
  }
});

// --- CUSTOMER PAYMENTS & ESTIMATE LEDGER ---
app.get('/api/customer-ledger', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const allowed =
      (await canAccessModule(req, 'reports', 'view')) ||
      (await canAccessModule(req, 'billing', 'view')) ||
      (await canAccessModule(req, 'customers', 'view'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const [customers, dispatches, payments, paidByCustomer] = await Promise.all([
      prisma.customer.findMany({
        where: { status: 'Active' },
        orderBy: { name: 'asc' },
        select: { id: true, name: true, city: true, mobile: true }
      }),
      prisma.factoryDispatch.findMany({
        where: { destinationType: 'TRANSPORTER', estimateTotal: { gt: 0 } },
        orderBy: [{ date: 'desc' }, { id: 'desc' }],
        select: {
          id: true,
          challanNo: true,
          estimateNo: true,
          date: true,
          customerId: true,
          customerName: true,
          estimateTotal: true
        }
      }),
      prisma.customerPayment.findMany({
        orderBy: [{ date: 'desc' }, { id: 'desc' }],
        include: { customer: { select: { id: true, name: true, city: true } } },
        take: 100 // only the recent list; totals below count every payment
      }),
      prisma.customerPayment.groupBy({
        by: ['customerId'],
        _sum: { amount: true },
        _max: { date: true }
      })
    ]);

    const estMap = new Map();
    const paidMap = new Map();
    const countMap = new Map();
    const lastDispMap = new Map();
    const lastPayMap = new Map();

    for (const d of dispatches) {
      if (!d.customerId) continue;
      const cid = d.customerId;
      estMap.set(cid, (estMap.get(cid) || 0) + Number(d.estimateTotal || 0));
      countMap.set(cid, (countMap.get(cid) || 0) + 1);
      if (!lastDispMap.has(cid)) lastDispMap.set(cid, d.date);
    }

    for (const p of paidByCustomer) {
      paidMap.set(p.customerId, Number(p._sum.amount || 0));
      lastPayMap.set(p.customerId, p._max.date);
    }

    let totalReceivable = 0;
    let totalCollected = 0;
    const rows = customers.map((c) => {
      const totalEstimates = Number((estMap.get(c.id) || 0).toFixed(2));
      const totalPaid = Number((paidMap.get(c.id) || 0).toFixed(2));
      const pendingBalance = Number((totalEstimates - totalPaid).toFixed(2));
      totalReceivable += totalEstimates;
      totalCollected += totalPaid;
      return {
        id: c.id,
        name: c.name,
        city: c.city,
        mobile: c.mobile,
        totalEstimates,
        totalPaid,
        pendingBalance,
        dispatchCount: countMap.get(c.id) || 0,
        lastDispatchDate: lastDispMap.get(c.id) || null,
        lastPaymentDate: lastPayMap.get(c.id) || null
      };
    });

    rows.sort((a, b) => b.pendingBalance - a.pendingBalance || a.name.localeCompare(b.name));

    res.json({
      totals: {
        totalReceivable: Number(totalReceivable.toFixed(2)),
        totalCollected: Number(totalCollected.toFixed(2)),
        totalPending: Number((totalReceivable - totalCollected).toFixed(2))
      },
      customers: rows,
      recentPayments: payments
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/customer-ledger/:customerId', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const allowed =
      (await canAccessModule(req, 'reports', 'view')) ||
      (await canAccessModule(req, 'billing', 'view')) ||
      (await canAccessModule(req, 'customers', 'view'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const customerId = parseInt(req.params.customerId, 10);
    const [customer, dispatches, payments] = await Promise.all([
      prisma.customer.findUnique({
        where: { id: customerId },
        select: { id: true, name: true, city: true, mobile: true }
      }),
      prisma.factoryDispatch.findMany({
        where: {
          customerId,
          destinationType: 'TRANSPORTER',
          estimateTotal: { gt: 0 }
        },
        orderBy: [{ date: 'asc' }, { id: 'asc' }]
      }),
      prisma.customerPayment.findMany({
        where: { customerId },
        orderBy: [{ date: 'asc' }, { id: 'asc' }]
      })
    ]);

    if (!customer) return res.status(404).json({ error: 'Customer not found.' });

    const entries = [
      ...dispatches.map((d) => ({
        entryType: 'ESTIMATE',
        id: d.id,
        refNo: d.estimateNo || `EST-${String(d.id).padStart(4, '0')}`,
        challanNo: d.challanNo,
        date: d.date,
        debit: Number(d.estimateTotal || 0),
        credit: 0,
        mode: d.transporterName || 'Dispatch',
        notes: `${d.totalCartons} cases${d.lrNumber ? ` • LR: ${d.lrNumber}` : ''}`
      })),
      ...payments.map((p) => ({
        entryType: 'PAYMENT',
        id: p.id,
        refNo: p.receiptNo,
        challanNo: null,
        date: p.date,
        debit: 0,
        credit: Number(p.amount || 0),
        mode: p.paymentMode,
        notes: [p.referenceNo, p.notes].filter(Boolean).join(' • ')
      }))
    ];

    entries.sort((a, b) => new Date(a.date) - new Date(b.date) || a.id - b.id);

    let running = 0;
    const timeline = entries.map((e) => {
      running = Number((running + e.debit - e.credit).toFixed(2));
      return { ...e, balanceAfter: running };
    });

    res.json({
      customer,
      currentBalance: running,
      entries: timeline
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/customer-payments', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const allowed =
      (await canAccessModule(req, 'billing', 'add')) ||
      (await canAccessModule(req, 'reports', 'edit')) ||
      (await canAccessModule(req, 'customers', 'edit'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const { date, customerId, amount, paymentMode, referenceNo, dispatchId, notes } = req.body || {};
    const parsedCid = parseInt(customerId, 10);
    const cleanAmount = Number(parseFloat(amount || 0).toFixed(2)) || 0;
    if (!Number.isFinite(parsedCid)) {
      return res.status(400).json({ error: 'Customer is required.' });
    }
    if (cleanAmount <= 0) {
      return res.status(400).json({ error: 'Payment amount must be greater than 0.' });
    }

    const saved = await prisma.$transaction(async (tx) => {
      const cust = await tx.customer.findUnique({ where: { id: parsedCid } });
      if (!cust) throw new Error('Customer not found.');

      const placeholder = `RCP-TMP-${Date.now()}-${Math.floor(Math.random() * 1000)}`;
      const created = await tx.customerPayment.create({
        data: {
          receiptNo: placeholder,
          date: date ? new Date(date) : new Date(),
          customerId: parsedCid,
          amount: cleanAmount,
          paymentMode: String(paymentMode || 'Cash').trim() || 'Cash',
          referenceNo: referenceNo ? String(referenceNo).trim() : null,
          dispatchId: dispatchId ? parseInt(dispatchId, 10) : null,
          notes: notes ? String(notes).trim() : null,
          createdBy: String(req.user?.username || 'admin')
        }
      });
      const receiptNo = `RCP-${String(created.id).padStart(4, '0')}`;
      const finalRow = await tx.customerPayment.update({
        where: { id: created.id },
        data: { receiptNo },
        include: { customer: { select: { id: true, name: true, city: true } } }
      });
      await writeAuditLog(tx, req, {
        module: 'CustomerPayment',
        action: 'CREATE',
        recordId: finalRow.id,
        targetDate: date,
        summary: `Recorded ${receiptNo} from ${cust.name}: ₹${cleanAmount.toFixed(2)} (${finalRow.paymentMode})`,
        afterData: { id: finalRow.id, receiptNo, customerId: parsedCid, amount: cleanAmount }
      });
      return finalRow;
    });

    res.json(saved);
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

app.delete('/api/customer-payments/:id', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const allowed =
      (await canAccessModule(req, 'billing', 'delete')) ||
      (await canAccessModule(req, 'reports', 'edit'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const payId = parseInt(req.params.id, 10);
    await prisma.$transaction(async (tx) => {
      const existing = await tx.customerPayment.findUnique({
        where: { id: payId },
        include: { customer: { select: { name: true } } }
      });
      if (!existing) throw new Error('Payment receipt not found.');
      await tx.customerPayment.delete({ where: { id: payId } });
      await writeAuditLog(tx, req, {
        module: 'CustomerPayment',
        action: 'DELETE',
        recordId: existing.id,
        targetDate: existing.date,
        summary: `Deleted ${existing.receiptNo} (${existing.customer?.name || 'Customer'}: ₹${Number(existing.amount || 0).toFixed(2)})`,
        beforeData: { id: existing.id, receiptNo: existing.receiptNo, amount: Number(existing.amount || 0) }
      });
    });

    res.json({ ok: true });
  } catch (err) {
    const code = err.message === 'Payment receipt not found.' ? 404 : 400;
    res.status(code).json({ error: err.message });
  }
});

// Separate TRANS (Tax-Only) Customer Register — isolated from Estimate Ledger & P&L
app.get('/api/trans-ledger', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const allowed =
      (await canAccessModule(req, 'reports', 'view')) ||
      (await canAccessModule(req, 'billing', 'view'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const invoices = await prisma.invoice.findMany({
      where: { settlementMode: 'TAX_ONLY' },
      orderBy: [{ date: 'desc' }, { id: 'desc' }],
      select: {
        id: true,
        number: true,
        series: true,
        date: true,
        customer: true,
        subtotal: true,
        tax: true,
        grand_total: true,
        ewayBillNo: true,
        vehicleNo: true,
      },
    });

    const totalTaxOnly = Number(
      invoices.reduce((sum, inv) => sum + Number(inv.tax || 0), 0).toFixed(2)
    );
    res.json({
      totalTaxOnly,
      count: invoices.length,
      invoices: invoices.map((inv) => ({
        ...inv,
        subtotal: Number(inv.subtotal || 0),
        tax: Number(inv.tax || 0),
        grand_total: Number(inv.grand_total || 0),
      })),
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Stock Ledger Routes
app.get('/api/stock', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'stock', 'view');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    const stock = await prisma.stockLedger.findMany({
      include: { godown: true },
      where: { qty: { gt: 0 } },
      orderBy: { product: 'asc' }
    });
    res.json(stock);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Vehicles Routes
app.get('/api/vehicles', async (req, res) => {
  try {
    const vehicles = await prisma.vehicle.findMany({ orderBy: { no: 'asc' } });
    res.json(vehicles);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/vehicles', async (req, res) => {
  try {
    const { id, no, name, owner_name, owner_phone, drivers } = req.body;
    const parsedId = id ? parseInt(id, 10) : 0;
    const cleanNo = String(no || '').trim().toUpperCase();
    const allowed = await canAccessModule(req, 'vehicles', parsedId > 0 ? 'edit' : 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    if (!cleanNo) {
      return res.status(400).json({ error: 'Vehicle number is required.' });
    }

    const dup = await prisma.vehicle.findFirst({
      where: {
        no: { equals: cleanNo, mode: 'insensitive' },
        ...(parsedId > 0 ? { id: { not: parsedId } } : {})
      }
    });
    if (dup) {
      return res.status(400).json({ error: `Vehicle "${dup.no}" already exists.` });
    }

    const vehicle = await prisma.$transaction(async (tx) => {
      const dataPayload = {
        no: cleanNo,
        name: name ? String(name).trim() : null,
        owner_name: owner_name ? String(owner_name).trim() : null,
        owner_phone: owner_phone ? String(owner_phone).trim() : null,
        drivers: Array.isArray(drivers) ? drivers : []
      };

      if (parsedId > 0) {
        const existing = await tx.vehicle.findUnique({ where: { id: parsedId } });
        if (!existing) throw new Error('Vehicle not found.');
        const updated = await tx.vehicle.update({
          where: { id: parsedId },
          data: dataPayload
        });
        await writeAuditLog(tx, req, {
          module: 'Vehicle',
          action: 'UPDATE',
          recordId: updated.id,
          summary: `Updated vehicle "${updated.no}"`,
          beforeData: { id: existing.id, no: existing.no, name: existing.name },
          afterData: { id: updated.id, no: updated.no, name: updated.name }
        });
        return updated;
      }

      const created = await tx.vehicle.create({ data: dataPayload });
      await writeAuditLog(tx, req, {
        module: 'Vehicle',
        action: 'CREATE',
        recordId: created.id,
        summary: `Created vehicle "${created.no}"`,
        afterData: { id: created.id, no: created.no, name: created.name }
      });
      return created;
    });
    res.json(vehicle);
  } catch (err) {
    const code = err.message === 'Vehicle not found.' ? 404 : 400;
    res.status(code).json({ error: err.message });
  }
});

// Transfers Routes
app.post('/api/transfers', async (req, res) => {
  const { date, vehicleId, driverName, remarks, freightCharge, unloadingCharge, items } = req.body;
  try {
    const allowed = await canAccessModule(req, 'transfers', 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    if (!Array.isArray(items) || items.length === 0) {
      return res.status(400).json({ error: 'At least one transfer item is required.' });
    }

    const freight = Math.max(0, Number(parseFloat(freightCharge || 0).toFixed(2)) || 0);
    const unloading = Math.max(0, Number(parseFloat(unloadingCharge || 0).toFixed(2)) || 0);
    const extraTotal = Number((freight + unloading).toFixed(2));

    const result = await prisma.$transaction(async (tx) => {
      const godownIds = [...new Set(items.flatMap((i) => [parseInt(i.fromGodownId, 10), parseInt(i.toGodownId, 10)]).filter(Boolean))];
      const godownRows = await tx.godown.findMany({ where: { id: { in: godownIds } } });
      const godownMap = new Map(godownRows.map((g) => [g.id, g]));

      const preparedItems = [];
      let totalQty = 0;

      // 1. Validate godowns, positive qty, and decrement source StockLedger sequentially
      for (const rawItem of items) {
        const fromGodownId = parseInt(rawItem.fromGodownId, 10);
        const toGodownId = parseInt(rawItem.toGodownId, 10);
        const itemQty = roundQty(parseFloat(rawItem.qty));
        const prodName = String(rawItem.product || '').trim();

        if (!fromGodownId || !toGodownId || !prodName || !Number.isFinite(itemQty) || itemQty <= 0) {
          throw new Error('Every transfer line requires valid source godown, destination godown, product, and positive quantity.');
        }
        if (fromGodownId === toGodownId) {
          throw new Error(`Source and destination godowns cannot be the same for ${prodName}.`);
        }

        const fromG = godownMap.get(fromGodownId);
        const toG = godownMap.get(toGodownId);
        if (!fromG || fromG.status === 'Inactive') {
          throw new Error(`Source godown is missing or inactive for ${prodName}.`);
        }
        if (!toG || toG.status === 'Inactive') {
          throw new Error(`Destination godown is missing or inactive for ${prodName}.`);
        }

        const sourceStock = await tx.stockLedger.findUnique({
          where: { godownId_product: { godownId: fromGodownId, product: prodName } }
        });
        if (!sourceStock || sourceStock.qty < itemQty) {
          throw new Error(`Insufficient stock for ${prodName} in ${fromG.name}. Available: ${sourceStock?.qty || 0}.`);
        }

        const unitRate = Number(sourceStock.avgRate || 0);
        const lineValue = Number((unitRate * itemQty).toFixed(2));
        const nextSrcQty = roundQty(sourceStock.qty - itemQty);
        const nextSrcValue = nextSrcQty > 0 ? Math.max(0, Number((parseFloat(sourceStock.value) - lineValue).toFixed(2))) : 0;

        await tx.stockLedger.update({
          where: { id: sourceStock.id },
          data: {
            qty: nextSrcQty,
            value: nextSrcValue,
            avgRate: nextSrcQty > 0 ? nextSrcValue / nextSrcQty : unitRate
          }
        });

        totalQty = roundQty(totalQty + itemQty);
        preparedItems.push({
          fromGodownId,
          toGodownId,
          productId: rawItem.productId || sourceStock.productId || null,
          product: prodName,
          qty: itemQty,
          rate: unitRate,
          value: lineValue,
          freightShare: 0
        });
      }

      // 2. Pro-rate 2nd-leg transfer freight + unloading across items by line value
      if (extraTotal > 0 && preparedItems.length > 0) {
        const totalMoveValue = preparedItems.reduce((s, i) => s + i.value, 0);
        let largestIdx = 0;
        for (let i = 0; i < preparedItems.length; i++) {
          if (preparedItems[i].value > preparedItems[largestIdx].value) largestIdx = i;
        }
        let allocatedSoFar = 0;
        for (let i = 0; i < preparedItems.length; i++) {
          if (i === largestIdx) continue;
          const share = totalMoveValue > 0
            ? Number(((extraTotal * preparedItems[i].value) / totalMoveValue).toFixed(2))
            : Number((extraTotal / preparedItems.length).toFixed(2));
          preparedItems[i].freightShare = share;
          allocatedSoFar = Number((allocatedSoFar + share).toFixed(2));
        }
        preparedItems[largestIdx].freightShare = Math.max(0, Number((extraTotal - allocatedSoFar).toFixed(2)));
      }

      // 3. Increment destination StockLedger with lineValue + freightShare
      for (const item of preparedItems) {
        const landedDestValue = Number((item.value + item.freightShare).toFixed(2));
        const destStock = await tx.stockLedger.findUnique({
          where: { godownId_product: { godownId: item.toGodownId, product: item.product } }
        });
        if (destStock) {
          const nextDestQty = roundQty(destStock.qty + item.qty);
          const nextDestValue = Number((parseFloat(destStock.value) + landedDestValue).toFixed(2));
          await tx.stockLedger.update({
            where: { id: destStock.id },
            data: {
              qty: nextDestQty,
              value: nextDestValue,
              avgRate: nextDestQty > 0 ? nextDestValue / nextDestQty : item.rate
            }
          });
        } else {
          await tx.stockLedger.create({
            data: {
              godownId: item.toGodownId,
              productId: item.productId,
              product: item.product,
              qty: item.qty,
              value: landedDestValue,
              avgRate: item.qty > 0 ? landedDestValue / item.qty : item.rate
            }
          });
        }
      }

      // 4. Create transfer document with collision-proof sequential number
      const placeholder = `TRF-TMP-${Date.now()}-${Math.floor(Math.random() * 1000)}`;
      const created = await tx.stockTransfer.create({
        data: {
          number: placeholder,
          date: new Date(date),
          vehicleId: vehicleId ? parseInt(vehicleId, 10) : null,
          driverName: driverName ? String(driverName).trim() : null,
          remarks: remarks ? String(remarks).trim() : null,
          qty: totalQty,
          freightCharge: freight,
          unloadingCharge: unloading,
          items: { create: preparedItems }
        }
      });
      const seqNumber = `TRF-${String(created.id).padStart(4, '0')}`;
      const transfer = await tx.stockTransfer.update({
        where: { id: created.id },
        data: { number: seqNumber },
        include: { items: { include: { fromGodown: true, toGodown: true } }, vehicle: true }
      });

      await writeAuditLog(tx, req, {
        module: 'Transfer',
        action: 'CREATE',
        recordId: transfer.id,
        targetDate: date,
        summary: extraTotal > 0
          ? `Transferred ${totalQty} qty across ${preparedItems.length} item(s) (${transfer.number}, +₹${extraTotal.toFixed(2)} freight/unloading)`
          : `Transferred ${totalQty} qty across ${preparedItems.length} item(s) (${transfer.number})`,
        afterData: {
          id: transfer.id,
          number: transfer.number,
          qty: totalQty,
          freightCharge: freight,
          unloadingCharge: unloading,
          items: preparedItems.map((i) => ({ product: i.product, qty: i.qty, fromGodownId: i.fromGodownId, toGodownId: i.toGodownId, freightShare: i.freightShare }))
        }
      });

      return transfer;
    });
    res.json(result);
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

app.delete('/api/transfers/:id', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'transfers', 'delete');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    const transferId = parseInt(req.params.id, 10);

    await prisma.$transaction(async (tx) => {
      const transfer = await tx.stockTransfer.findUnique({
        where: { id: transferId },
        include: { items: true }
      });
      if (!transfer) throw new Error('Stock transfer record not found.');
      if (transfer.inwardTripId != null) {
        throw new Error(`Cannot reverse ${transfer.number}: it is linked to an Inward Trip. Reverse the trip first.`);
      }

      for (const item of transfer.items) {
        const destStock = await tx.stockLedger.findUnique({
          where: { godownId_product: { godownId: item.toGodownId, product: item.product } }
        });
        if (!destStock || destStock.qty < item.qty) {
          throw new Error(
            `Cannot reverse ${transfer.number}: "${item.product}" in destination godown only has ${destStock?.qty || 0} left (need ${item.qty}).`
          );
        }

        const lineValue = Number(item.value || 0);
        const destReverseValue = Number((lineValue + Number(item.freightShare || 0)).toFixed(2));
        const unitRate = Number(item.rate || 0);
        const nextDestQty = roundQty(destStock.qty - item.qty);
        const nextDestValue = nextDestQty > 0 ? Math.max(0, Number((parseFloat(destStock.value) - destReverseValue).toFixed(2))) : 0;

        await tx.stockLedger.update({
          where: { id: destStock.id },
          data: {
            qty: nextDestQty,
            value: nextDestValue,
            avgRate: nextDestQty > 0 ? nextDestValue / nextDestQty : unitRate
          }
        });

        const srcStock = await tx.stockLedger.findUnique({
          where: { godownId_product: { godownId: item.fromGodownId, product: item.product } }
        });
        if (srcStock) {
          const nextSrcQty = roundQty(srcStock.qty + item.qty);
          const nextSrcValue = Number((parseFloat(srcStock.value) + lineValue).toFixed(2));
          await tx.stockLedger.update({
            where: { id: srcStock.id },
            data: {
              qty: nextSrcQty,
              value: nextSrcValue,
              avgRate: nextSrcQty > 0 ? nextSrcValue / nextSrcQty : unitRate
            }
          });
        } else {
          await tx.stockLedger.create({
            data: {
              godownId: item.fromGodownId,
              productId: item.productId || null,
              product: item.product,
              qty: item.qty,
              value: lineValue,
              avgRate: unitRate
            }
          });
        }
      }

      await tx.stockTransfer.delete({ where: { id: transfer.id } });
      await writeAuditLog(tx, req, {
        module: 'Transfer',
        action: 'DELETE',
        recordId: transfer.id,
        targetDate: transfer.date,
        summary: `Reversed stock transfer ${transfer.number} (${transfer.qty} qty restored to source godown)`,
        beforeData: {
          id: transfer.id,
          number: transfer.number,
          qty: transfer.qty,
          items: transfer.items.map((i) => ({ product: i.product, qty: i.qty, fromGodownId: i.fromGodownId, toGodownId: i.toGodownId }))
        }
      });
    });

    res.json({ ok: true });
  } catch (err) {
    const code = err.message === 'Stock transfer record not found.' ? 404 : 400;
    res.status(code).json({ error: err.message });
  }
});

// History Routes for Reports
app.get('/api/history/invoices', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const allowed =
      (await canAccessModule(req, 'billing', 'view')) ||
      (await canAccessModule(req, 'reports', 'view'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    const where = {};
    if (req.user && req.user.role === 'REP') {
      where.repId = req.user.id;
    }
    const invoices = await prisma.invoice.findMany({
      where,
      orderBy: { date: 'desc' },
      include: { items: true, charges: true }
    });
    res.json(invoices);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/history/purchases', async (req, res) => {
  try {
    const allowed =
      (await canAccessModule(req, 'purchase', 'view')) ||
      (await canAccessModule(req, 'reports', 'view'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    const purchases = await prisma.purchase.findMany({
      orderBy: { date: 'desc' },
      include: {
        items: { include: { godown: true } },
        inwardTrip: { select: { id: true, number: true } }
      }
    });
    res.json(purchases);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/history/transfers', async (req, res) => {
  try {
    const allowed =
      (await canAccessModule(req, 'transfers', 'view')) ||
      (await canAccessModule(req, 'reports', 'view'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    const [transfers, dispatches, products] = await Promise.all([
      prisma.stockTransfer.findMany({
        orderBy: { date: 'desc' },
        include: {
          vehicle: true,
          items: { include: { fromGodown: true, toGodown: true } }
        }
      }),
      prisma.factoryDispatch.findMany({
        orderBy: [{ date: 'desc' }, { id: 'desc' }],
        include: { items: true }
      }),
      prisma.product.findMany({
        where: { type: 'FG' },
        select: { id: true, rate: true }
      })
    ]);

    const rateById = new Map(products.map((p) => [p.id, parseFloat(p.rate || 0)]));
    const mappedDispatches = dispatches.map((d) => {
      const destLabel = d.destinationType === 'GODOWN'
        ? (d.toGodownName || 'Own Godown')
        : `${d.customerName ? `${d.customerName} via ` : ''}${d.transporterName || 'Transporter'}${d.lrNumber ? ` (LR: ${d.lrNumber})` : ''}`;
      return {
        id: 100000 + d.id,
        number: d.challanNo,
        date: d.date,
        vehicleId: null,
        vehicle: d.vehicleNo ? { id: 0, no: d.vehicleNo, name: null } : null,
        driverName: d.driverName || null,
        remarks: d.remarks || `Factory Dispatch (${d.destinationType})`,
        qty: d.totalCartons,
        items: d.items.map((it) => {
          const unitRate = rateById.get(it.productId) || 0;
          return {
            id: 100000 + it.id,
            fromGodownId: d.fromGodownId,
            toGodownId: d.toGodownId || 0,
            fromGodown: { id: d.fromGodownId, name: d.fromGodownName },
            toGodown: { id: d.toGodownId || 0, name: destLabel },
            productId: it.productId,
            product: it.productName,
            qty: it.cartons,
            rate: unitRate,
            value: Number((it.cartons * unitRate).toFixed(2))
          };
        })
      };
    });

    const combined = [...transfers, ...mappedDispatches].sort(
      (a, b) => new Date(b.date).getTime() - new Date(a.date).getTime()
    );
    res.json(combined);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Employees Routes
app.get('/api/employees', async (req, res) => {
  try {
    const allowed =
      (await canAccessModule(req, 'employees', 'view')) ||
      (await canAccessModule(req, 'production', 'view')) ||
      (await canAccessModule(req, 'payroll', 'view'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const employees = await prisma.employee.findMany({ orderBy: { name: 'asc' } });
    res.json(employees.map((emp) => sanitizeEmployeeForRole(emp, req)));
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

const normalizePaymentType = (val) => {
  const lower = String(val || '').trim().toLowerCase();
  if (lower === 'contractual') return 'Contractual';
  if (lower === 'monthly') return 'Monthly';
  return null;
};

const normalizeEmploymentType = (val) => {
  const lower = String(val || '').trim().toLowerCase();
  if (lower === 'regular') return 'Regular';
  if (lower === 'temporary' || lower === 'temp') return 'Temporary';
  return null;
};

app.post('/api/employees', async (req, res) => {
  const { id, name, mobile, role, salary, paymentType, employmentType, unit, status } = req.body;
  const currentStatus = status || 'Active';
  try {
    const allowed = await canAccessModule(req, 'employees', id ? 'edit' : 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    if (!name || !String(name).trim()) {
      return res.status(400).json({ error: 'Employee name is required.' });
    }

    const cleanPaymentType = paymentType === undefined
      ? null
      : normalizePaymentType(paymentType);
    if (paymentType !== undefined && !cleanPaymentType) {
      return res.status(400).json({ error: 'Work type must be Contractual or Monthly.' });
    }

    const cleanEmploymentType = employmentType === undefined
      ? null
      : normalizeEmploymentType(employmentType);
    if (employmentType !== undefined && !cleanEmploymentType) {
      return res.status(400).json({ error: 'Worker category must be Regular or Temporary.' });
    }

    if (id) {
      const empId = parseInt(id);
      const existing = await prisma.employee.findUnique({ where: { id: empId } });
      if (!existing) {
        return res.status(404).json({ error: 'Employee not found.' });
      }

      const nextEmploymentType = cleanEmploymentType || existing.employmentType || 'Regular';
      if (existing.employmentType === 'Temporary' && nextEmploymentType === 'Regular' && !isAdminUser(req)) {
        return res.status(403).json({ error: 'Only Admin can convert a Temporary worker to Regular.' });
      }

      const updateData = {
        name: String(name).trim(),
        mobile: mobile || null,
        role: role || null,
        paymentType: cleanPaymentType || existing.paymentType || 'Monthly',
        employmentType: nextEmploymentType,
        unit: unit || null,
        status: currentStatus
      };
      if (existing.employmentType === 'Temporary' && nextEmploymentType === 'Regular') {
        updateData.regularizedAt = existing.regularizedAt || new Date();
      }
      // Preserve Admin-managed salary when edited by Supervisor
      if (!isSupervisorUser(req) && salary !== undefined && salary !== null && salary !== '') {
        updateData.salary = parseFloat(salary || 0);
      }

      const employee = await prisma.$transaction(async (tx) => {
        const updatedEmp = await tx.employee.update({
          where: { id: empId },
          data: updateData
        });

        const changed = [];
        if (existing.name !== updatedEmp.name) changed.push(`name: ${existing.name} -> ${updatedEmp.name}`);
        if ((existing.role || '') !== (updatedEmp.role || '')) changed.push(`dept: ${existing.role || '-'} -> ${updatedEmp.role || '-'}`);
        if ((existing.paymentType || '') !== (updatedEmp.paymentType || '')) changed.push(`type: ${existing.paymentType} -> ${updatedEmp.paymentType}`);
        if ((existing.employmentType || '') !== (updatedEmp.employmentType || '')) changed.push(`category: ${existing.employmentType} -> ${updatedEmp.employmentType}`);
        if ((existing.status || '') !== (updatedEmp.status || '')) changed.push(`status: ${existing.status} -> ${updatedEmp.status}`);
        if (!isSupervisorUser(req) && Number(existing.salary || 0) !== Number(updatedEmp.salary || 0)) {
          changed.push(`salary: ₹${Number(existing.salary || 0)} -> ₹${Number(updatedEmp.salary || 0)}`);
        }

        await writeAuditLog(tx, req, {
          module: 'employees',
          action: 'UPDATE',
          recordId: updatedEmp.id,
          employeeId: updatedEmp.id,
          employeeName: updatedEmp.name,
          isBackdated: false,
          summary: changed.length > 0
            ? `Updated worker: ${changed.join(', ')}`
            : `Updated worker details (${updatedEmp.employmentType}, ${updatedEmp.role || 'General'})`,
          beforeData: {
            name: existing.name,
            mobile: existing.mobile,
            role: existing.role,
            paymentType: existing.paymentType,
            employmentType: existing.employmentType,
            status: existing.status,
            unit: existing.unit,
            salary: Number(existing.salary || 0),
          },
          afterData: {
            name: updatedEmp.name,
            mobile: updatedEmp.mobile,
            role: updatedEmp.role,
            paymentType: updatedEmp.paymentType,
            employmentType: updatedEmp.employmentType,
            status: updatedEmp.status,
            unit: updatedEmp.unit,
            salary: Number(updatedEmp.salary || 0),
          },
        });

        return updatedEmp;
      });
      return res.json(sanitizeEmployeeForRole(employee, req));
    } else {
      const initialEmploymentType = cleanEmploymentType || 'Regular';
      const employee = await prisma.$transaction(async (tx) => {
        const createdEmp = await tx.employee.create({
          data: {
            name: String(name).trim(),
            mobile: mobile || null,
            role: role || null,
            salary: isSupervisorUser(req) ? 0 : parseFloat(salary || 0),
            paymentType: cleanPaymentType || 'Monthly',
            employmentType: initialEmploymentType,
            regularizedAt: initialEmploymentType === 'Regular' ? new Date() : null,
            unit: unit || null,
            status: currentStatus
          }
        });

        await writeAuditLog(tx, req, {
          module: 'employees',
          action: 'CREATE',
          recordId: createdEmp.id,
          employeeId: createdEmp.id,
          employeeName: createdEmp.name,
          isBackdated: false,
          summary: `Added ${createdEmp.employmentType} worker (${createdEmp.role || 'General'}, ${createdEmp.paymentType})`,
          afterData: {
            name: createdEmp.name,
            mobile: createdEmp.mobile,
            role: createdEmp.role,
            paymentType: createdEmp.paymentType,
            employmentType: createdEmp.employmentType,
            status: createdEmp.status,
            unit: createdEmp.unit,
            salary: Number(createdEmp.salary || 0),
          },
        });

        return createdEmp;
      });
      return res.json(sanitizeEmployeeForRole(employee, req));
    }
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/employees/:id/make-regular', async (req, res) => {
  try {
    if (!isAdminUser(req)) {
      return res.status(403).json({ error: 'Only Admin can convert a Temporary worker to Regular.' });
    }
    const empId = parseInt(req.params.id);
    if (!Number.isFinite(empId)) {
      return res.status(400).json({ error: 'Invalid employee ID.' });
    }

    const existing = await prisma.employee.findUnique({ where: { id: empId } });
    if (!existing) {
      return res.status(404).json({ error: 'Employee not found.' });
    }

    const { paymentType, salary } = req.body || {};
    const updateData = {
      employmentType: 'Regular',
      regularizedAt: existing.regularizedAt || new Date(),
    };

    if (paymentType !== undefined) {
      const cleanPaymentType = normalizePaymentType(paymentType);
      if (!cleanPaymentType) {
        return res.status(400).json({ error: 'Work type must be Contractual or Monthly.' });
      }
      updateData.paymentType = cleanPaymentType;
    }

    if (salary !== undefined && salary !== null && salary !== '') {
      const parsedSalary = parseFloat(salary);
      if (!Number.isFinite(parsedSalary) || parsedSalary < 0) {
        return res.status(400).json({ error: 'Salary/rate must be a valid non-negative number.' });
      }
      updateData.salary = parsedSalary;
    }

    const updated = await prisma.$transaction(async (tx) => {
      const regEmp = await tx.employee.update({
        where: { id: empId },
        data: updateData,
      });

      await writeAuditLog(tx, req, {
        module: 'employees',
        action: 'UPDATE',
        recordId: regEmp.id,
        employeeId: regEmp.id,
        employeeName: regEmp.name,
        isBackdated: false,
        summary: `Converted Temporary worker to Regular (${regEmp.paymentType}, salary ₹${Number(regEmp.salary || 0)})`,
        beforeData: {
          employmentType: existing.employmentType,
          paymentType: existing.paymentType,
          salary: Number(existing.salary || 0),
        },
        afterData: {
          employmentType: regEmp.employmentType,
          paymentType: regEmp.paymentType,
          salary: Number(regEmp.salary || 0),
        },
      });

      return regEmp;
    });
    res.json(updated);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.delete('/api/employees/:id', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'employees', 'delete');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const empId = parseInt(req.params.id);
    const existing = await prisma.employee.findUnique({ where: { id: empId } });
    if (!existing) return res.status(404).json({ error: 'Employee not found.' });

    await prisma.$transaction(async (tx) => {
      await tx.employee.delete({ where: { id: empId } });
      await writeAuditLog(tx, req, {
        module: 'employees',
        action: 'DELETE',
        recordId: existing.id,
        employeeId: existing.id,
        employeeName: existing.name,
        isBackdated: false,
        summary: `Deleted ${existing.employmentType} worker (${existing.role || 'General'})`,
        beforeData: {
          name: existing.name,
          role: existing.role,
          paymentType: existing.paymentType,
          employmentType: existing.employmentType,
          status: existing.status,
          advanceBalance: Number(existing.advanceBalance || 0),
        },
      });
    });
    res.json({ message: 'Employee deleted' });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Payroll Routes (Admin / authorized HR Staff only — blocked for Supervisor & Rep)
app.get('/api/payrolls', async (req, res) => {
  try {
    if (isSupervisorUser(req) || isRepUser(req)) {
      return res.status(403).json({ error: 'Payroll access restricted.' });
    }
    const allowed = await canAccessModule(req, 'payroll', 'view');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const payrolls = await prisma.payroll.findMany({
      include: { employee: true },
      orderBy: { createdAt: 'desc' }
    });
    res.json(payrolls);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// --- AUDIT LOGGING HELPERS (Append-Only Anti-Malpractice Trail) ---
function getTodayIstIsoDate() {
  const istMs = Date.now() + 330 * 60 * 1000;
  return new Date(istMs).toISOString().split('T')[0];
}

function toIsoDateOnly(val) {
  if (!val) return null;
  if (val instanceof Date) return val.toISOString().split('T')[0];
  const s = String(val).trim();
  return s.length >= 10 ? s.slice(0, 10) : s;
}

function isBackdatedIsoDate(targetIso) {
  if (!targetIso) return false;
  return targetIso < getTodayIstIsoDate();
}

function extractClientIp(req) {
  const fwd = req.headers['x-forwarded-for'];
  if (typeof fwd === 'string' && fwd.trim()) {
    return fwd.split(',')[0].trim();
  }
  return req.ip || null;
}

function simplifyProductionItems(items) {
  return (items || [])
    .filter((i) => parseInt(i.quantity || 0, 10) > 0)
    .map((i) => ({
      itemName: String(i.itemName || '').trim(),
      quantity: parseInt(i.quantity || 0, 10),
    }))
    .sort((a, b) => a.itemName.localeCompare(b.itemName));
}

function formatProductionDiff(action, beforeItems, afterItems) {
  const beforeMap = new Map();
  for (const i of simplifyProductionItems(beforeItems)) {
    beforeMap.set(i.itemName, (beforeMap.get(i.itemName) || 0) + i.quantity);
  }
  const afterMap = new Map();
  for (const i of simplifyProductionItems(afterItems)) {
    afterMap.set(i.itemName, (afterMap.get(i.itemName) || 0) + i.quantity);
  }

  if (action === 'CREATE') {
    const parts = [];
    let total = 0;
    for (const [name, qty] of afterMap.entries()) {
      parts.push(`${name}: ${qty}`);
      total += qty;
    }
    return `Created (${total} pcs): ${parts.join(', ')}`;
  }

  if (action === 'DELETE') {
    const parts = [];
    let total = 0;
    for (const [name, qty] of beforeMap.entries()) {
      parts.push(`${name}: ${qty}`);
      total += qty;
    }
    return `Deleted (${total} pcs): ${parts.join(', ')}`;
  }

  const allNames = Array.from(new Set([...beforeMap.keys(), ...afterMap.keys()])).sort();
  const diffs = [];
  for (const name of allNames) {
    const oldQty = beforeMap.get(name) || 0;
    const newQty = afterMap.get(name) || 0;
    if (oldQty !== newQty) {
      const delta = newQty - oldQty;
      const sign = delta > 0 ? `+${delta}` : `${delta}`;
      diffs.push(`${name}: ${oldQty} -> ${newQty} (${sign})`);
    }
  }
  return diffs.length > 0 ? diffs.join(', ') : 'Saved without quantity changes';
}

async function writeAuditLog(tx, req, payload) {
  const user = req.user || {};
  const targetDate = toIsoDateOnly(payload.targetDate);
  const backdated =
    typeof payload.isBackdated === 'boolean'
      ? payload.isBackdated
      : isBackdatedIsoDate(targetDate);

  return tx.auditLog.create({
    data: {
      module: payload.module,
      action: payload.action,
      recordId: payload.recordId ?? null,
      targetDate,
      employeeId: payload.employeeId ?? null,
      employeeName: payload.employeeName ?? null,
      userId: user.id ? parseInt(user.id, 10) : null,
      username: String(user.username || 'unknown'),
      userRole: String(user.role || 'Unknown'),
      summary: String(payload.summary || ''),
      beforeData: payload.beforeData ?? undefined,
      afterData: payload.afterData ?? undefined,
      isBackdated: backdated,
      ipAddress: extractClientIp(req),
    },
  });
}

app.post('/api/payrolls', async (req, res) => {
  if (isSupervisorUser(req) || isRepUser(req)) {
    return res.status(403).json({ error: 'Payroll access restricted.' });
  }
  const allowed = await canAccessModule(req, 'payroll', 'add');
  if (!allowed) return res.status(403).json({ error: 'Access denied.' });

  const { employeeId, month, paymentType, daysWorked, basicSalary, allowance, deduction, netSalary, status, periodStr } = req.body;
  try {
    const result = await prisma.$transaction(async (tx) => {
      const empBefore = await tx.employee.findUnique({ where: { id: parseInt(employeeId) } });
      const prevBalance = empBefore ? parseFloat(empBefore.advanceBalance || 0) : 0;

      const payroll = await tx.payroll.create({
        data: {
          employeeId: parseInt(employeeId),
          month,
          paymentType: paymentType || 'Monthly',
          daysWorked: parseInt(daysWorked || 0),
          basicSalary: parseFloat(basicSalary || 0),
          allowance: parseFloat(allowance || 0),
          deduction: parseFloat(deduction || 0),
          netSalary: parseFloat(netSalary || 0),
          status: status || 'Paid'
        },
        include: { employee: true }
      });

      const deductAmt = parseFloat(deduction || 0);
      let newBalance = prevBalance;
      if (deductAmt > 0) {
        // Log it as RECOVERED advance
        await tx.employeeAdvance.create({
          data: {
            employeeId: parseInt(employeeId),
            date: new Date(),
            type: "RECOVERED",
            amount: deductAmt,
            description: `Payroll Deduction (${periodStr || month})`
          }
        });

        // Decrement advance balance
        if (empBefore) {
          newBalance = Math.max(0, prevBalance - deductAmt);
          await tx.employee.update({
            where: { id: parseInt(employeeId) },
            data: { advanceBalance: newBalance }
          });
        }
      }

      const periodLabel = periodStr || month || '';
      const netVal = parseFloat(netSalary || 0);
      const basicVal = parseFloat(basicSalary || 0);
      const allowVal = parseFloat(allowance || 0);
      await writeAuditLog(tx, req, {
        module: 'payroll',
        action: 'CREATE',
        recordId: payroll.id,
        targetDate: getTodayIstIsoDate(),
        employeeId: parseInt(employeeId),
        employeeName: payroll.employee?.name || empBefore?.name || null,
        summary: `Payroll ${periodLabel}: Net ₹${netVal.toFixed(2)} (Basic ₹${basicVal.toFixed(2)}, Allow ₹${allowVal.toFixed(2)}, Deduct ₹${deductAmt.toFixed(2)})`,
        beforeData: { advanceBalance: prevBalance },
        afterData: {
          month,
          periodStr: periodLabel,
          paymentType: payroll.paymentType,
          daysWorked: payroll.daysWorked,
          basicSalary: basicVal,
          allowance: allowVal,
          deduction: deductAmt,
          netSalary: netVal,
          advanceBalance: newBalance,
        },
        isBackdated: false,
      });

      return payroll;
    });

    res.json(result);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Employee Advances Routes
app.get('/api/advances', async (req, res) => {
  try {
    const allowed =
      (await canAccessModule(req, 'advances', 'view')) ||
      (await canAccessModule(req, 'employees', 'view'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const limit = Math.min(parseInt(req.query.limit) || 50, 200);
    const advances = await prisma.employeeAdvance.findMany({
      take: limit,
      orderBy: [{ date: 'desc' }, { id: 'desc' }],
      include: {
        employee: {
          select: { id: true, name: true, role: true, advanceBalance: true, status: true }
        }
      }
    });
    res.json(advances);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/advances/:employeeId', async (req, res) => {
  try {
    const allowed =
      (await canAccessModule(req, 'advances', 'view')) ||
      (await canAccessModule(req, 'employees', 'view'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const advances = await prisma.employeeAdvance.findMany({
      where: { employeeId: parseInt(req.params.employeeId) },
      orderBy: [{ date: 'desc' }, { id: 'desc' }]
    });
    res.json(advances);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/advances', async (req, res) => {
  const { employeeId, date, amount, description } = req.body;
  try {
    const allowed =
      (await canAccessModule(req, 'advances', 'add')) ||
      (await canAccessModule(req, 'employees', 'edit'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const parsedAmount = parseFloat(amount);
    if (!employeeId || !Number.isFinite(parsedAmount) || parsedAmount <= 0) {
      return res.status(400).json({ error: 'Valid employeeId and positive amount are required.' });
    }

    const advIsoDate = toIsoDateOnly(date || getTodayIstIsoDate());
    const result = await prisma.$transaction(async (tx) => {
      const emp = await tx.employee.findUnique({ where: { id: parseInt(employeeId) } });
      const oldBalance = emp ? parseFloat(emp.advanceBalance || 0) : 0;
      const newBalance = oldBalance + parsedAmount;

      const advance = await tx.employeeAdvance.create({
        data: {
          employeeId: parseInt(employeeId),
          date: normalizeUtcDate(advIsoDate),
          type: "GIVEN",
          amount: parsedAmount,
          description: description || "Advance Given"
        }
      });

      if (emp) {
        await tx.employee.update({
          where: { id: parseInt(employeeId) },
          data: { advanceBalance: newBalance }
        });
      }

      await writeAuditLog(tx, req, {
        module: 'advances',
        action: 'CREATE',
        recordId: advance.id,
        targetDate: advIsoDate,
        employeeId: parseInt(employeeId),
        employeeName: emp?.name || null,
        summary: `Advance Given ₹${parsedAmount.toFixed(2)} (${advance.description}) • Balance ₹${oldBalance.toFixed(2)} -> ₹${newBalance.toFixed(2)}`,
        beforeData: { advanceBalance: oldBalance },
        afterData: {
          type: 'GIVEN',
          amount: parsedAmount,
          description: advance.description,
          advanceBalance: newBalance,
        },
      });

      return advance;
    });
    res.json(result);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Daily Production Routes
function normalizeWipDepartmentKey(roleOrCat) {
  const s = String(roleOrCat || '').trim().toLowerCase();
  if (!s) return '';
  if (s.includes('pack') || s.includes('box')) return 'box_packing';
  if (s.includes('tape')) return 'tape';
  if (s.includes('chemical') || s.includes('dip')) return 'chemical';
  if (s.includes('valayam') || s.includes('ring')) return 'valayam';
  return s;
}

function buildWipRateLookup(wipProducts) {
  const byDeptAndName = new Map();
  const byNameOnly = new Map();
  for (const p of wipProducts) {
    const nameKey = String(p.name || '').trim().toLowerCase();
    const deptKey = normalizeWipDepartmentKey(p.category);
    const rate = parseFloat(p.rate || 0);
    if (deptKey) {
      byDeptAndName.set(`${deptKey}::${nameKey}`, rate);
    }
    if (!byNameOnly.has(nameKey) || rate > 0) {
      byNameOnly.set(nameKey, rate);
    }
  }
  return {
    getRate(itemName, employeeRole) {
      const nameKey = String(itemName || '').trim().toLowerCase();
      const deptKey = normalizeWipDepartmentKey(employeeRole);
      if (deptKey && byDeptAndName.has(`${deptKey}::${nameKey}`)) {
        return byDeptAndName.get(`${deptKey}::${nameKey}`);
      }
      return byNameOnly.get(nameKey) || 0;
    }
  };
}

const resolveProductionItems = async (
  tx,
  items,
  allowClientRates,
  preloadedLookup = null,
  employeeRole = null
) => {
  let lookup = preloadedLookup;
  if (!lookup) {
    const wipProducts = await tx.product.findMany({
      where: { type: 'WIP' },
      select: { name: true, category: true, rate: true }
    });
    lookup = buildWipRateLookup(wipProducts);
  }

  let computedTotalAmount = 0;
  const normalizedItems = (items || [])
    .map((item) => {
      const quantity = parseInt(item.quantity || 0);
      const itemName = String(item.itemName || '').trim();
      const serverRate = lookup.getRate(itemName, employeeRole);
      const clientRate = parseFloat(item.pieceRate || 0);
      const pieceRate = allowClientRates && clientRate > 0 ? clientRate : serverRate;
      const lineTotal = quantity * pieceRate;
      computedTotalAmount += lineTotal;
      return {
        itemName,
        quantity,
        pieceRate,
        total: Number(lineTotal.toFixed(2))
      };
    })
    .filter((item) => item.itemName && item.quantity > 0);

  return {
    items: normalizedItems,
    totalAmount: Number(computedTotalAmount.toFixed(2))
  };
};

app.get('/api/production/daily', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'production', 'view');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const { date, startDate, endDate, limit } = req.query;
    const where = {};
    if (date) {
      const { start, end } = getUtcDayBounds(date);
      where.date = { gte: start, lte: end };
    } else if (startDate && endDate) {
      where.date = {
        gte: getUtcDayBounds(startDate).start,
        lte: getUtcDayBounds(endDate).end
      };
    }

    const records = await prisma.dailyProduction.findMany({
      where,
      include: { employee: true, items: true },
      orderBy: [{ date: 'desc' }, { id: 'desc' }],
      ...(limit ? { take: Math.min(parseInt(limit) || 100, 500) } : {})
    });
    res.json(records.map((r) => sanitizeProductionForRole(r, req)));
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/production/daily', async (req, res) => {
  const { id, date, employeeId, items } = req.body;
  try {
    const allowed = await canAccessModule(req, 'production', id ? 'edit' : 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const allowClientRates = !isSupervisorUser(req);
    const normalizedDate = normalizeUtcDate(date);

    const prodIsoDate = toIsoDateOnly(date);
    const record = await prisma.$transaction(async (tx) => {
      const emp = await tx.employee.findUnique({
        where: { id: parseInt(employeeId) },
        select: { role: true }
      });
      const resolved = await resolveProductionItems(
        tx,
        items,
        allowClientRates,
        null,
        emp?.role || null
      );

      if (id) {
        const beforeRec = await tx.dailyProduction.findUnique({
          where: { id: parseInt(id) },
          include: { items: true, employee: true }
        });
        await tx.dailyProductionItem.deleteMany({ where: { dailyProductionId: parseInt(id) } });
        const updated = await tx.dailyProduction.update({
          where: { id: parseInt(id) },
          data: {
            date: normalizedDate,
            employeeId: parseInt(employeeId),
            totalAmount: resolved.totalAmount,
            items: { create: resolved.items }
          },
          include: { items: true, employee: true }
        });
        const beforeItems = simplifyProductionItems(beforeRec?.items);
        const afterItems = simplifyProductionItems(updated.items);
        await writeAuditLog(tx, req, {
          module: 'production',
          action: 'UPDATE',
          recordId: updated.id,
          targetDate: prodIsoDate,
          employeeId: updated.employeeId,
          employeeName: updated.employee?.name || beforeRec?.employee?.name || null,
          summary: formatProductionDiff('UPDATE', beforeItems, afterItems),
          beforeData: { items: beforeItems },
          afterData: { items: afterItems },
        });
        await assertTapeProductionCoversPacked(tx);
        return updated;
      }

      const created = await tx.dailyProduction.create({
        data: {
          date: normalizedDate,
          employeeId: parseInt(employeeId),
          totalAmount: resolved.totalAmount,
          items: { create: resolved.items }
        },
        include: { items: true, employee: true }
      });
      const afterItems = simplifyProductionItems(created.items);
      await writeAuditLog(tx, req, {
        module: 'production',
        action: 'CREATE',
        recordId: created.id,
        targetDate: prodIsoDate,
        employeeId: created.employeeId,
        employeeName: created.employee?.name || null,
        summary: formatProductionDiff('CREATE', [], afterItems),
        beforeData: null,
        afterData: { items: afterItems },
      });
      return created;
    });

    res.json(sanitizeProductionForRole(record, req));
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

app.post('/api/production/daily/bulk', async (req, res) => {
  const { date, entries } = req.body;
  try {
    const allowed = await canAccessModule(req, 'production', 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    if (!date || !Array.isArray(entries)) {
      return res.status(400).json({ error: 'date and entries array are required.' });
    }

    const allowClientRates = !isSupervisorUser(req);
    const normalizedDate = normalizeUtcDate(date);
    const { start, end } = getUtcDayBounds(date);

    const savedRecords = await prisma.$transaction(async (tx) => {
      // Optimization: Preload WIP product rates once for the entire batch
      const wipProducts = await tx.product.findMany({
        where: { type: 'WIP' },
        select: { name: true, category: true, rate: true }
      });
      const preloadedLookup = buildWipRateLookup(wipProducts);

      // Collect all valid employee IDs in the batch
      const empIds = entries
        .map((e) => parseInt(e.employeeId))
        .filter((id) => Boolean(id));

      const batchEmployees = empIds.length
        ? await tx.employee.findMany({
            where: { id: { in: empIds } },
            select: { id: true, role: true, name: true }
          })
        : [];
      const roleByEmpId = new Map(batchEmployees.map((e) => [e.id, e.role]));

      // Optimization: Fetch existing day records (with items & employee for audit diff) in one query
      const allExisting = await tx.dailyProduction.findMany({
        where: {
          employeeId: { in: empIds },
          date: { gte: start, lte: end }
        },
        include: { items: true, employee: true },
        orderBy: { id: 'asc' }
      });

      const existingByEmpId = new Map();
      for (const rec of allExisting) {
        if (!existingByEmpId.has(rec.employeeId)) {
          existingByEmpId.set(rec.employeeId, []);
        }
        existingByEmpId.get(rec.employeeId).push(rec);
      }

      const bulkIsoDate = toIsoDateOnly(date);
      const results = [];
      for (const entry of entries) {
        const empId = parseInt(entry.employeeId);
        if (!empId) continue;

        const resolved = await resolveProductionItems(
          tx,
          entry.items,
          allowClientRates,
          preloadedLookup,
          roleByEmpId.get(empId) || null
        );
        const existingForDay = existingByEmpId.get(empId) || [];
        const beforeItems = simplifyProductionItems(
          existingForDay.flatMap((r) => r.items || [])
        );

        if (resolved.items.length === 0) {
          if (existingForDay.length > 0) {
            await tx.dailyProduction.deleteMany({
              where: { id: { in: existingForDay.map((r) => r.id) } }
            });
            await writeAuditLog(tx, req, {
              module: 'production',
              action: 'DELETE',
              recordId: existingForDay[0].id,
              targetDate: bulkIsoDate,
              employeeId: empId,
              employeeName: existingForDay[0].employee?.name || null,
              summary: formatProductionDiff('DELETE', beforeItems, []),
              beforeData: { items: beforeItems },
              afterData: { items: [] },
            });
          }
          continue;
        }

        if (existingForDay.length > 0) {
          const primaryId = existingForDay[0].id;
          if (existingForDay.length > 1) {
            await tx.dailyProduction.deleteMany({
              where: { id: { in: existingForDay.slice(1).map((r) => r.id) } }
            });
          }
          await tx.dailyProductionItem.deleteMany({ where: { dailyProductionId: primaryId } });
          const updated = await tx.dailyProduction.update({
            where: { id: primaryId },
            data: {
              date: normalizedDate,
              totalAmount: resolved.totalAmount,
              items: { create: resolved.items }
            },
            include: { items: true, employee: true }
          });
          const afterItems = simplifyProductionItems(updated.items);
          await writeAuditLog(tx, req, {
            module: 'production',
            action: 'UPDATE',
            recordId: updated.id,
            targetDate: bulkIsoDate,
            employeeId: empId,
            employeeName: updated.employee?.name || existingForDay[0].employee?.name || null,
            summary: formatProductionDiff('UPDATE', beforeItems, afterItems),
            beforeData: { items: beforeItems },
            afterData: { items: afterItems },
          });
          results.push(updated);
        } else {
          const created = await tx.dailyProduction.create({
            data: {
              date: normalizedDate,
              employeeId: empId,
              totalAmount: resolved.totalAmount,
              items: { create: resolved.items }
            },
            include: { items: true, employee: true }
          });
          const afterItems = simplifyProductionItems(created.items);
          await writeAuditLog(tx, req, {
            module: 'production',
            action: 'CREATE',
            recordId: created.id,
            targetDate: bulkIsoDate,
            employeeId: empId,
            employeeName: created.employee?.name || null,
            summary: formatProductionDiff('CREATE', [], afterItems),
            beforeData: null,
            afterData: { items: afterItems },
          });
          results.push(created);
        }
      }
      await assertTapeProductionCoversPacked(tx);
      return results;
    });

    res.json({
      savedCount: savedRecords.length,
      records: savedRecords.map((r) => sanitizeProductionForRole(r, req))
    });
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

app.delete('/api/production/daily/:id', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'production', 'delete');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const recId = parseInt(req.params.id);
    await prisma.$transaction(async (tx) => {
      const existing = await tx.dailyProduction.findUnique({
        where: { id: recId },
        include: { items: true, employee: true }
      });
      if (!existing) return;

      const beforeItems = simplifyProductionItems(existing.items);
      await tx.dailyProduction.delete({ where: { id: recId } });
      await assertTapeProductionCoversPacked(tx);
      await writeAuditLog(tx, req, {
        module: 'production',
        action: 'DELETE',
        recordId: existing.id,
        targetDate: toIsoDateOnly(existing.date),
        employeeId: existing.employeeId,
        employeeName: existing.employee?.name || null,
        summary: formatProductionDiff('DELETE', beforeItems, []),
        beforeData: { items: beforeItems },
        afterData: null,
      });
    });
    res.json({ message: 'Daily production deleted' });
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

// --- ADMIN-ONLY AUDIT LOGS (Read-Only, Strictly No Edit/Delete) ---
app.get('/api/admin/audit-logs', async (req, res) => {
  try {
    if (!req.user || String(req.user.role || '').toLowerCase() !== 'admin') {
      return res.status(403).json({ error: 'Admin access required to view audit logs.' });
    }

    const { module: mod, action, username, search, onlyFlagged, limit } = req.query;
    const take = Math.min(Math.max(parseInt(limit, 10) || 100, 1), 300);

    const where = {};
    if (mod && mod !== 'all') where.module = String(mod);
    if (action && action !== 'all') where.action = String(action).toUpperCase();
    if (username && username !== 'all') where.username = String(username);
    if (String(onlyFlagged || '').toLowerCase() === 'true') {
      where.OR = [{ isBackdated: true }, { action: 'DELETE' }];
    }
    if (search && String(search).trim()) {
      const q = String(search).trim();
      where.AND = [
        ...(where.AND || []),
        {
          OR: [
            { employeeName: { contains: q, mode: 'insensitive' } },
            { username: { contains: q, mode: 'insensitive' } },
            { summary: { contains: q, mode: 'insensitive' } },
            { targetDate: { contains: q, mode: 'insensitive' } },
          ],
        },
      ];
    }

    const [logs, distinctUsers] = await Promise.all([
      prisma.auditLog.findMany({
        where,
        orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
        take,
      }),
      prisma.auditLog.findMany({
        select: { username: true },
        distinct: ['username'],
        orderBy: { username: 'asc' },
      }),
    ]);

    res.json({
      logs,
      users: distinctUsers.map((u) => u.username).filter(Boolean),
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/production/aggregate', async (req, res) => {
  const { employeeId, startDate, endDate } = req.query; // 'YYYY-MM-DD' format
  try {
    if (isSupervisorUser(req) || isRepUser(req)) {
      return res.status(403).json({ error: 'Wage aggregate access restricted.' });
    }
    const allowed = await canAccessModule(req, 'payroll', 'view');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    if (!employeeId || !startDate || !endDate) {
      return res.status(400).json({ error: 'employeeId, startDate, and endDate are required' });
    }

    const start = getUtcDayBounds(startDate).start;
    const end = getUtcDayBounds(endDate).end;

    const [details, wipProducts, emp] = await Promise.all([
      prisma.dailyProduction.findMany({
        where: {
          employeeId: parseInt(employeeId),
          date: { gte: start, lte: end }
        },
        include: { items: true },
        orderBy: { date: 'asc' }
      }),
      prisma.product.findMany({
        where: { type: 'WIP' },
        select: { name: true, category: true, rate: true }
      }),
      prisma.employee.findUnique({
        where: { id: parseInt(employeeId) },
        select: { role: true }
      })
    ]);

    const rateLookup = buildWipRateLookup(wipProducts);

    // Fallback to department-matched WIP product rate when pieceRate/totalAmount was recorded as 0
    let grandTotal = 0;
    const enrichedDetails = details.map((log) => {
      let logAmount = 0;
      const items = log.items.map((item) => {
        const storedRate = parseFloat(item.pieceRate || 0);
        const effectiveRate =
          storedRate > 0 ? storedRate : rateLookup.getRate(item.itemName, emp?.role || null);
        const storedTotal = parseFloat(item.total || 0);
        const effectiveTotal = storedTotal > 0 ? storedTotal : item.quantity * effectiveRate;
        logAmount += effectiveTotal;
        return {
          ...item,
          pieceRate: effectiveRate,
          total: Number(effectiveTotal.toFixed(2))
        };
      });
      const finalLogAmount = logAmount > 0 ? logAmount : parseFloat(log.totalAmount || 0);
      grandTotal += finalLogAmount;
      return {
        ...log,
        totalAmount: Number(finalLogAmount.toFixed(2)),
        items
      };
    });

    res.json({ totalAmount: Number(grandTotal.toFixed(2)), details: enrichedDetails });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Company Profiles (Branches) Routes
app.get('/api/company-profiles', async (req, res) => {
  try {
    const profiles = await prisma.companyProfile.findMany({ 
      orderBy: { name: 'asc' },
      include: { billingSeries: true }
    });
    res.json(profiles);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/company-profiles', async (req, res) => {
  const { id, name, gstin, address, city, district, state, pincode, status, addresses } = req.body;
  try {
    if (id) {
      const profile = await prisma.companyProfile.update({
        where: { id: parseInt(id) },
        data: { name, gstin, address, city, district, state, pincode, status: status || 'Active', addresses: addresses || [] }
      });
      res.json(profile);
    } else {
      const profile = await prisma.companyProfile.create({
        data: { name, gstin, address, city, district, state, pincode, status: status || 'Active', addresses: addresses || [] }
      });
      res.json(profile);
    }
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.delete('/api/company-profiles/:id', async (req, res) => {
  try {
    await prisma.companyProfile.delete({ where: { id: parseInt(req.params.id) } });
    res.json({ message: 'Profile deleted' });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Billing Series Routes
app.post('/api/billing-series', async (req, res) => {
  const { id, companyProfileId, prefix, name, docType, lastNumber, status } = req.body;
  try {
    if (id) {
      const series = await prisma.billingSeries.update({
        where: { id: parseInt(id) },
        data: { prefix, name, docType: docType || 'INV', lastNumber: parseInt(lastNumber || 0), status: status || 'Active' }
      });
      res.json(series);
    } else {
      const series = await prisma.billingSeries.create({
        data: { companyProfileId: parseInt(companyProfileId), prefix, name, docType: docType || 'INV', lastNumber: parseInt(lastNumber || 0), status: status || 'Active' }
      });
      res.json(series);
    }
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.delete('/api/billing-series/:id', async (req, res) => {
  try {
    await prisma.billingSeries.delete({ where: { id: parseInt(req.params.id) } });
    res.json({ message: 'Billing series deleted' });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// ==========================================
// LEGACY ERP ROUTES (READ-ONLY)
// ==========================================

app.get('/api/legacy/customers', async (req, res) => {
  try {
    const data = await prisma.legacy_Customer.findMany({
      orderBy: { id: 'asc' }
    });
    res.json(data);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/legacy/suppliers', async (req, res) => {
  try {
    const data = await prisma.legacy_Supplier.findMany({
      orderBy: { id: 'asc' }
    });
    res.json(data);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/legacy/purchases', async (req, res) => {
  try {
    const data = await prisma.legacy_Purchase.findMany({
      orderBy: { id: 'desc' }
    });
    res.json(data);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/legacy/purchases/:purchaseId/particulars', async (req, res) => {
  try {
    const data = await prisma.legacy_PurchaseParticular.findMany({
      where: { PurchaseID: parseInt(req.params.purchaseId) }
    });
    res.json(data);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Legacy Payroll endpoints
app.get('/api/legacy/employees', async (req, res) => {
  try {
    const data = await prisma.legacy_Employee.findMany({
      orderBy: { id: 'asc' }
    });
    res.json(data);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/legacy/workentries', async (req, res) => {
  try {
    const data = await prisma.legacy_Workentry.findMany({
      orderBy: { id: 'desc' },
      take: 200 // Limit to avoid massive payload
    });
    res.json(data);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/legacy/workentries/:workId/particulars', async (req, res) => {
  try {
    const data = await prisma.legacy_WorkentryParticular.findMany({
      where: { ID: parseInt(req.params.workId) }
    });
    res.json(data);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/legacy/payroll-products', async (req, res) => {
  try {
    const data = await prisma.legacy_PayrollProduct.findMany({
      orderBy: { id: 'asc' }
    });
    res.json(data);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Extra Legacy endpoints
app.get('/api/legacy/payments', async (req, res) => {
  try {
    const data = await prisma.legacy_Payment.findMany({
      orderBy: { id: 'desc' }
    });
    res.json(data);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/legacy/estimates', async (req, res) => {
  try {
    const data = await prisma.legacy_Estimate.findMany({
      orderBy: { id: 'desc' }
    });
    res.json(data);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/legacy/estimates/:salesId/details', async (req, res) => {
  try {
    const salesId = parseInt(req.params.salesId);
    const particulars = await prisma.legacy_EstimateParticular.findMany({
      where: { SalesID: salesId }
    });
    const charges = await prisma.legacy_EstimateCharge.findMany({
      where: { SalesID: salesId }
    });
    res.json({ particulars, charges });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/legacy/purchases/:purchaseId/charges', async (req, res) => {
  try {
    const data = await prisma.legacy_PurchaseCharge.findMany({
      where: { PurchaseID: parseInt(req.params.purchaseId) }
    });
    res.json(data);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/legacy/analytics', async (req, res) => {
  try {
    const purchases = await prisma.legacy_Purchase.findMany({ select: { Netamount: true } });
    const totalPurchases = purchases.reduce((sum, p) => sum + (parseFloat(p.Netamount) || 0), 0);

    const estimates = await prisma.legacy_Estimate.findMany({ select: { Netamount: true } });
    const totalEstimates = estimates.reduce((sum, e) => sum + (parseFloat(e.Netamount) || 0), 0);

    const wages = await prisma.legacy_Workentry.findMany({ select: { Netamount: true } });
    const totalWages = wages.reduce((sum, w) => sum + (parseFloat(w.Netamount) || 0), 0);

    const payments = await prisma.legacy_Payment.findMany({ select: { Paymentamount: true } });
    const totalPayments = payments.reduce((sum, p) => sum + (parseFloat(p.Paymentamount) || 0), 0);

    const counts = {
      customers: await prisma.legacy_Customer.count(),
      suppliers: await prisma.legacy_Supplier.count(),
      employees: await prisma.legacy_Employee.count(),
      purchases: purchases.length,
      estimates: estimates.length,
      workentries: wages.length
    };

    res.json({ financials: { totalPurchases, totalEstimates, totalWages, totalPayments }, counts });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/legacy/analytics/products', async (req, res) => {
  try {
    const items = await prisma.legacy_PurchaseParticular.findMany({
      select: { Productname: true },
      distinct: ['Productname'],
      where: { Productname: { not: null } }
    });
    res.json(items.map(i => i.Productname).filter(Boolean).sort());
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/legacy/analytics/price-trends', async (req, res) => {
  try {
    const { product } = req.query;
    if (!product) return res.status(400).json({ error: 'Product name required' });

    const history = await prisma.legacy_PurchaseParticular.findMany({
      where: { Productname: product },
      select: { Purchasedate: true, Purchaserate: true, Qty: true },
    });

    // We need to parse dates because they are stored as strings "DD-MM-YYYY"
    const parsedHistory = history.map(h => {
      let dStr = h.Purchasedate || '';
      let parts = dStr.split('-');
      let dt = parts.length === 3 ? new Date(`${parts[2]}-${parts[1]}-${parts[0]}`) : new Date(0);
      return {
        date: dStr,
        parsedDate: dt,
        rate: parseFloat(h.Purchaserate) || 0,
        qty: parseFloat(h.Qty) || 0
      };
    }).sort((a, b) => a.parsedDate - b.parsedDate);

    // Calculate percent change from previous purchase
    const trends = parsedHistory.map((item, idx, arr) => {
      let prevRate = idx > 0 ? arr[idx-1].rate : item.rate;
      let pctChange = prevRate > 0 ? ((item.rate - prevRate) / prevRate) * 100 : 0;
      return {
        date: item.date,
        rate: item.rate,
        qty: item.qty,
        pctChange: pctChange.toFixed(2)
      };
    });

    res.json(trends);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// =========================================
// GSTIN VERIFICATION (APPYFLOW)
// =========================================
app.get('/api/gstin/:gstin', async (req, res) => {
  const { gstin } = req.params;
  const apiKey = process.env.APPYFLOW_API_KEY;

  if (!apiKey) {
    console.log(`[Mock GSTIN] API Key missing, returning mock data for ${gstin}`);
    // Mock response for testing the UI flow without an API key
    return res.json({
      gstin: gstin,
      legalName: "MOCK ENTERPRISES (TESTING)",
      tradeName: "MOCK SHOP",
      address: "123 Mock Street, Fake City",
      city: "Mock City",
      district: "Virudhunagar",
      state: "Tamil Nadu",
      pincode: "626123",
      status: "Active",
      addresses: [
        {
          type: "Principal Place",
          address: "123 Mock Street, Fake City",
          city: "Mock City",
          district: "Virudhunagar",
          state: "Tamil Nadu",
          pincode: "626123"
        }
      ]
    });
  }

  const https = require('https');
  const url = `https://appyflow.in/api/verifyGST?gstNo=${gstin}&key_secret=${apiKey}`;

  https.get(url, (apiRes) => {
    let rawData = '';
    apiRes.on('data', (chunk) => { rawData += chunk; });
    apiRes.on('end', () => {
      try {
        const data = JSON.parse(rawData);
        if (data && !data.error && data.taxpayerInfo) {
          const info = data.taxpayerInfo;
          const primaryAddress = info.pradr?.addr || {};
          const buildAddrStr = (addrInfo) =>
            [addrInfo.bno, addrInfo.bnm, addrInfo.st, addrInfo.loc, addrInfo.flno].filter(Boolean).join(', ');
          const addresses = [];

          if (info.pradr?.addr) {
            addresses.push({
              type: 'Principal Place',
              address: buildAddrStr(primaryAddress),
              city: primaryAddress.loc || primaryAddress.city || primaryAddress.dst || '',
              district: primaryAddress.dst || '',
              state: primaryAddress.stcd || '',
              pincode: primaryAddress.pncd || ''
            });
          }

          if (Array.isArray(info.adadr)) {
            info.adadr.forEach((ad, idx) => {
              if (ad.addr) {
                addresses.push({
                  type: `Additional Place ${idx + 1}`,
                  address: buildAddrStr(ad.addr),
                  city: ad.addr.loc || ad.addr.city || ad.addr.dst || '',
                  district: ad.addr.dst || '',
                  state: ad.addr.stcd || '',
                  pincode: ad.addr.pncd || ''
                });
              }
            });
          }

          res.json({
            gstin: info.gstin,
            legalName: info.lgnm,
            tradeName: info.tradeNam || info.lgnm,
            address: `${primaryAddress.bno || ''} ${primaryAddress.st || ''} ${primaryAddress.loc || ''}`.trim(),
            city: primaryAddress.loc || primaryAddress.city || primaryAddress.dst || '',
            district: primaryAddress.dst || '',
            state: info.pradr?.addr?.stcd || '',
            pincode: primaryAddress.pncd || '',
            status: info.sts || 'Active',
            addresses
          });
        } else {
          res.status(400).json({ error: "Invalid GSTIN or data not found from Appyflow." });
        }
      } catch (e) {
        console.error("Appyflow JSON Parse Error:", e.message);
        res.status(500).json({ error: "Failed to parse GSTIN response." });
      }
    });
  }).on('error', (error) => {
    console.error("Appyflow API Error:", error.message);
    res.status(500).json({ error: "Failed to verify GSTIN via Appyflow." });
  });
});

// ==========================================
// MASTER - PRODUCTS
// ==========================================

// ==========================================
// E-WAY BILL REPORTING
// ==========================================

app.get('/api/ewaybill/reports/recent', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const allowed =
      (await canAccessModule(req, 'reports', 'view')) ||
      (await canAccessModule(req, 'billing', 'view'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    const days = parseInt(req.query.days) || 7;
    const { email } = getWhitebooksConfig();
    const session = await ensureWhitebooksSession();
    if (!session.ok) {
      return res.status(502).json({ error: session.message, details: session.details });
    }

    // 2. Fetch past N days concurrently via Promise.allSettled
    const dayIndices = Array.from({ length: days }, (_, i) => i);
    const dayPromises = dayIndices.map(async (i) => {
      const dateObj = new Date();
      dateObj.setDate(dateObj.getDate() - i);
      const dd = String(dateObj.getDate()).padStart(2, '0');
      const mm = String(dateObj.getMonth() + 1).padStart(2, '0');
      const yyyy = dateObj.getFullYear();
      const dateStr = `${dd}/${mm}/${yyyy}`;

      const ewayUrl = `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/getewaybillsbydate?email=${encodeURIComponent(email)}&date=${encodeURIComponent(dateStr)}`;
      try {
        const { response: ewayResp, data: ewayData } = await whitebooksRequest(ewayUrl, { method: 'GET' });
        if (ewayResp.ok && (ewayData.status_cd === '1' || ewayData.status_cd === 1)) {
          return { success: true, date: dateStr, data: ewayData.data };
        }
        const errList = Array.isArray(ewayData?.error) ? ewayData.error : [];
        const isNoRecords = errList.some((e) => String(e?.errorCode || '') === '418');
        if (isNoRecords) {
          return { success: true, date: dateStr, data: [] };
        }
        return { success: false, date: dateStr, error: ewayData.error || ewayData };
      } catch (err) {
        return { success: false, date: dateStr, error: err.message };
      }
    });

    const settled = await Promise.allSettled(dayPromises);
    const results = [];
    const errors = [];
    for (const res of settled) {
      if (res.status === 'fulfilled') {
        if (res.value.success) {
          results.push({ date: res.value.date, data: res.value.data });
        } else {
          errors.push({ date: res.value.date, error: res.value.error });
        }
      } else {
        errors.push({ error: res.reason?.message || 'Request failed' });
      }
    }

    res.json({ 
       message: `Fetched past ${days} days`, 
       totalDaysSuccess: results.length,
       totalDaysFailed: errors.length,
       data: results,
       errors: errors
    });

  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/ewaybill/monitor', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const allowed =
      (await canAccessModule(req, 'reports', 'view')) ||
      (await canAccessModule(req, 'billing', 'view'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const days = Math.min(30, Math.max(1, parseInt(req.query.days, 10) || 15));
    const companyProfileId = req.query.companyProfileId
      ? parseInt(req.query.companyProfileId, 10)
      : null;

    const { email, gstin: wbGstin } = getWhitebooksConfig();
    let portalDayResults = [];
    let portalSyncNote = 'Portal sync skipped (Whitebooks not configured).';

    if (email && wbGstin) {
      const session = await ensureWhitebooksSession();
      if (session.ok) {
        const dayIndices = Array.from({ length: Math.min(days, 15) }, (_, i) => i);
        const settled = await Promise.allSettled(
          dayIndices.map(async (i) => {
            const d = new Date();
            d.setDate(d.getDate() - i);
            const dateStr = `${String(d.getDate()).padStart(2, '0')}/${String(d.getMonth() + 1).padStart(2, '0')}/${d.getFullYear()}`;
            const ewayUrl = `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/getewaybillsbydate?email=${encodeURIComponent(email)}&date=${encodeURIComponent(dateStr)}`;
            const { response: ewayResp, data: ewayData } = await whitebooksRequest(ewayUrl, { method: 'GET' });
            if (ewayResp.ok && (ewayData.status_cd === '1' || ewayData.status_cd === 1)) {
              return { date: dateStr, data: ewayData.data };
            }
            return { date: dateStr, data: [] };
          })
        );
        portalDayResults = settled
          .filter((s) => s.status === 'fulfilled')
          .map((s) => s.value);
        portalSyncNote = `Synced ${portalDayResults.length} days from Whitebooks for ${wbGstin}.`;
      } else {
        portalSyncNote = `Whitebooks session unavailable: ${session.message}`;
      }
    }

    const monitor = await ewayMonitor.buildEwayBillMonitor(prisma, {
      days,
      companyProfileId,
      portalDayResults,
      configuredWbGstin: wbGstin || '',
    });

    res.json({ ...monitor, portalSyncNote });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/ewaybill/cancel', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const allowed =
      (await canAccessModule(req, 'billing', 'edit')) ||
      (await canAccessModule(req, 'billing', 'add'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const cleanEwb = String(req.body?.ewbNo || '').replace(/\D/g, '');
    if (!cleanEwb || cleanEwb.length < 10) {
      return res.status(400).json({ error: 'Valid numeric 12-digit E-Way Bill No is required.' });
    }
    const cancelRsnCode = parseInt(req.body?.cancelRsnCode || 2, 10) || 2;
    const cancelRmrk = String(req.body?.cancelRmrk || 'Cancelled via Crackers ERP').slice(0, 100);
    const dummyMovementId = req.body?.dummyMovementId ? parseInt(req.body.dummyMovementId, 10) : null;
    const invoiceNo = req.body?.invoiceNo ? String(req.body.invoiceNo).trim() : null;

    const { email, gstin: wbGstin } = getWhitebooksConfig();
    if (!email || !wbGstin) {
      return res.status(400).json({ error: 'Whitebooks E-Way Bill credentials are not configured.' });
    }
    const session = await ensureWhitebooksSession();
    if (!session.ok) {
      return res.status(502).json({ error: session.message, details: session.details });
    }

    const canUrl = `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/canewb?email=${encodeURIComponent(email)}`;
    const { response: canResp, data: canData } = await whitebooksRequest(canUrl, {
      method: 'POST',
      body: {
        ewbNo: Number(cleanEwb),
        cancelRsnCode,
        cancelRmrk,
      },
    });

    if (!canResp.ok || canData.status_cd === '0' || canData.status_cd === 0) {
      const msg =
        canData.error?.message ||
        canData.status_desc ||
        canData.message ||
        'NIC / Whitebooks E-Way Bill cancellation failed.';
      return res.status(400).json({ error: msg, details: canData });
    }

    const now = new Date();
    await prisma.$transaction(async (tx) => {
      if (dummyMovementId) {
        await tx.dummyTransitMovement.updateMany({
          where: { id: dummyMovementId },
          data: {
            ewbStatus: 'CANCELLED_24H',
            cancelledAt: now,
            isDeleted: true,
            deletedAt: now,
          },
        });
      } else {
        await tx.dummyTransitMovement.updateMany({
          where: { ewbPartANo: cleanEwb },
          data: {
            ewbStatus: 'CANCELLED_24H',
            cancelledAt: now,
            isDeleted: true,
            deletedAt: now,
          },
        });
      }

      const matchingInvoice = invoiceNo
        ? await tx.invoice.findUnique({ where: { number: invoiceNo } })
        : await tx.invoice.findFirst({ where: { ewayBillNo: cleanEwb } });

      if (matchingInvoice) {
        const hist = Array.isArray(matchingInvoice.ewayBillHistory)
          ? [...matchingInvoice.ewayBillHistory]
          : [];
        hist.push({
          ewbNo: cleanEwb,
          cancelledAt: now.toISOString(),
          status: 'CANCELLED',
          reason: cancelRmrk,
        });
        await tx.invoice.update({
          where: { id: matchingInvoice.id },
          data: { ewayBillNo: null, ewayBillHistory: hist },
        });
      }

      await writeAuditLog(tx, req, {
        module: 'Billing',
        action: 'EWAY_BILL_CANCEL',
        recordId: matchingInvoice?.id || dummyMovementId || 0,
        targetDate: now,
        summary: `Cancelled E-Way Bill ${cleanEwb} on NIC Portal (${cancelRmrk})`,
        afterData: { ewbNo: cleanEwb, cancelRsnCode, cancelRmrk },
      });
    });

    res.json({
      success: true,
      ewbNo: cleanEwb,
      message: `E-Way Bill ${cleanEwb} cancelled on NIC Portal.`,
      portalResponse: canData,
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/ewaybill/update-vehicle', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const allowed =
      (await canAccessModule(req, 'billing', 'edit')) ||
      (await canAccessModule(req, 'billing', 'add'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const cleanEwb = String(req.body?.ewbNo || '').replace(/\D/g, '');
    const cleanVehicle = String(req.body?.vehicleNo || '').replace(/\s+/g, '').toUpperCase();
    const invoiceNo = req.body?.invoiceNo ? String(req.body.invoiceNo).trim() : null;
    const fromPlace = String(req.body?.fromPlace || 'Sivakasi').trim();
    const reasonRem = String(req.body?.reasonRem || 'Vehicle assigned at godown').slice(0, 100);

    if (!cleanEwb || cleanEwb.length < 10) {
      return res.status(400).json({ error: 'Valid E-Way Bill No is required.' });
    }
    if (!cleanVehicle) {
      return res.status(400).json({ error: 'Vehicle No is required.' });
    }

    const { email, gstin: wbGstin } = getWhitebooksConfig();
    if (!email || !wbGstin) {
      return res.status(400).json({ error: 'Whitebooks E-Way Bill credentials are not configured.' });
    }
    const session = await ensureWhitebooksSession();
    if (!session.ok) {
      return res.status(502).json({ error: session.message, details: session.details });
    }

    const vehUrl = `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/vehewb?email=${encodeURIComponent(email)}`;
    const { response: vehResp, data: vehData } = await whitebooksRequest(vehUrl, {
      method: 'POST',
      body: {
        ewbNo: Number(cleanEwb),
        vehicleNo: cleanVehicle,
        fromPlace,
        fromState: 33,
        reasonCode: '1',
        reasonRem,
        transMode: '1',
        vehicleType: 'R',
      },
    });

    if (!vehResp.ok || vehData.status_cd === '0' || vehData.status_cd === 0) {
      const msg =
        vehData.error?.message ||
        vehData.status_desc ||
        vehData.message ||
        'NIC / Whitebooks Part-B vehicle update failed.';
      return res.status(400).json({ error: msg, details: vehData });
    }

    await prisma.$transaction(async (tx) => {
      const inv = invoiceNo
        ? await tx.invoice.findUnique({ where: { number: invoiceNo } })
        : await tx.invoice.findFirst({ where: { ewayBillNo: cleanEwb } });
      if (inv) {
        await tx.invoice.update({
          where: { id: inv.id },
          data: { vehicleNo: cleanVehicle },
        });
      }
      await writeAuditLog(tx, req, {
        module: 'Billing',
        action: 'EWAY_BILL_PART_B',
        recordId: inv?.id || 0,
        targetDate: new Date(),
        summary: `Updated Part-B Vehicle ${cleanVehicle} on EWB ${cleanEwb}`,
        afterData: { ewbNo: cleanEwb, vehicleNo: cleanVehicle, invoiceNo },
      });
    });

    res.json({
      success: true,
      ewbNo: cleanEwb,
      vehicleNo: cleanVehicle,
      message: `Part-B updated with vehicle ${cleanVehicle} for EWB ${cleanEwb}.`,
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/dummy-movements/:id/ewaybill', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'billing', 'edit');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const id = parseInt(req.params.id, 10);
    const dm = await prisma.dummyTransitMovement.findUnique({
      where: { id },
      include: { companyProfile: true },
    });
    if (!dm) return res.status(404).json({ error: 'Dummy movement not found.' });

    const { email, gstin: wbGstin } = getWhitebooksConfig();
    if (!email || !wbGstin) {
      return res.status(400).json({ error: 'Whitebooks E-Way Bill credentials are not configured.' });
    }
    const fromGstin = String(dm.companyProfile?.gstin || '').trim().toUpperCase();
    if (fromGstin !== wbGstin) {
      return res.status(400).json({
        error: `E-Way Bill API is configured for ${wbGstin}, not ${fromGstin}. Configure ${dm.companyProfile?.name || fromGstin} credentials first.`,
      });
    }

    const session = await ensureWhitebooksSession();
    if (!session.ok) {
      return res.status(502).json({ error: session.message, details: session.details });
    }

    const toEntityUpper = String(dm.toEntity || 'AA').toUpperCase();
    const toProf = await prisma.companyProfile.findFirst({
      where: {
        gstin: toEntityUpper === 'SF' ? '33AEZFS6488M1ZR' : (toEntityUpper === 'KE' ? '33BIQPA6659A1ZF' : '33AAUFA0456C1ZR'),
      },
    });
    const fromPin = parseInt(String(dm.companyProfile?.pincode || '626123').replace(/\D/g, ''), 10) || 626123;
    const toPin = parseInt(String(toProf?.pincode || '626123').replace(/\D/g, ''), 10) || 626123;
    const val = Math.max(1, Number(dm.estimatedValue || 1));
    const d = new Date(dm.dispatchDate || new Date());
    const docDate = `${String(d.getDate()).padStart(2, '0')}/${String(d.getMonth() + 1).padStart(2, '0')}/${d.getFullYear()}`;

    const genUrl = `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/generateewaybill?email=${encodeURIComponent(email)}`;
    const { response: genResp, data: genData } = await whitebooksRequest(genUrl, {
      method: 'POST',
      body: {
        supplyType: 'O',
        subSupplyType: '1',
        docType: 'INV',
        docNo: dm.seriesNo,
        docDate,
        fromGstin,
        fromTrdName: dm.companyProfile?.name || fromGstin,
        fromAddr1: dm.dispatchAddress || dm.companyProfile?.address || 'Sivakasi',
        fromPlace: dm.companyProfile?.city || 'Sivakasi',
        fromPincode: fromPin,
        actFromStateCode: 33,
        fromStateCode: 33,
        toGstin: String(toProf?.gstin || '33AAUFA0456C1ZR').toUpperCase(),
        toTrdName: toProf?.name || toEntityUpper,
        toAddr1: dm.shipToAddress || toProf?.address || 'Sivakasi',
        toPlace: toProf?.city || 'Sivakasi',
        toPincode: toPin,
        actToStateCode: 33,
        toStateCode: 33,
        transactionType: 1,
        totalValue: val,
        cgstValue: 0,
        sgstValue: 0,
        igstValue: 0,
        cessValue: 0,
        totInvValue: val,
        transMode: '1',
        transDistance: '0',
        vehicleType: 'R',
        itemList: [
          {
            productName: String(dm.itemSummary || 'Fireworks').slice(0, 100),
            productDesc: String(dm.itemSummary || 'Fireworks').slice(0, 100),
            hsnCode: 36041000,
            quantity: 1,
            qtyUnit: 'BOX',
            taxableAmount: val,
            cgstRate: 0,
            sgstRate: 0,
            igstRate: 0,
          },
        ],
      },
    });

    const ewbNo = String(
      genData.ewayBillNo || genData.data?.ewayBillNo || genData.EwbNo || ''
    ).trim();
    if (!genResp.ok || genData.status_cd === '0' || genData.status_cd === 0 || !ewbNo) {
      const msg = genData.error?.message || genData.status_desc || genData.message || 'Whitebooks Part-A generation failed.';
      return res.status(400).json({ error: msg, details: genData });
    }

    const updated = await prisma.dummyTransitMovement.update({
      where: { id: dm.id },
      data: { ewbPartANo: ewbNo, ewbStatus: 'ACTIVE' },
    });
    res.json({ success: true, ewbNo, movement: updated });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Rep Dashboard Route
app.get('/api/rep/dashboard', async (req, res) => {
  try {
    if (!req.user || req.user.role !== 'REP') {
      return res.status(403).json({ error: "Access denied. Reps only." });
    }
    
    const repId = req.user.id;

    // Run queries concurrently
    const [approvedOrders, pendingOrdersCount, totalCustomers, recentOrders] = await Promise.all([
      // 1. Total Approved Sales
      prisma.salesOrder.findMany({
        where: { repId, status: 'APPROVED' },
        select: { subtotal: true, netTotal: true }
      }),
      // 2. Pending Orders Count
      prisma.salesOrder.count({
        where: { repId, status: { in: ['PENDING', 'PROFORMA'] } }
      }),
      // 3. Total Assigned Customers
      prisma.customer.count({
        where: { repId }
      }),
      // 4. Recent Orders
      prisma.salesOrder.findMany({
        where: { repId },
        orderBy: { createdAt: 'desc' },
        take: 10,
        include: {
          customer: { select: { name: true } }
        }
      })
    ]);

    const totalSales = approvedOrders.reduce((sum, order) => sum + parseFloat(order.netTotal || order.subtotal || 0), 0);
    
    const recentOrdersFormatted = recentOrders.map(ro => {
      let leadName = null;
      if (!ro.customer && ro.newCustomerData) {
        const lead = typeof ro.newCustomerData === 'string' ? JSON.parse(ro.newCustomerData) : ro.newCustomerData;
        leadName = lead?.name || null;
      }
      return {
        id: ro.id,
        orderNo: ro.orderNo || `SO-${String(ro.id).padStart(4, '0')}`,
        customerName: ro.customer ? ro.customer.name : (leadName || 'New Customer'),
        status: ro.status,
        subtotal: ro.netTotal && Number(ro.netTotal) > 0 ? ro.netTotal : ro.subtotal,
        date: ro.createdAt
      };
    });

    res.json({
      totalSales,
      pendingOrdersCount,
      totalCustomers,
      recentOrders: recentOrdersFormatted
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Sales Orders Routes
app.get('/api/sales-orders/proforma', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const where = { status: 'PROFORMA' };
    if (req.user && req.user.role === 'REP') {
      where.repId = req.user.id;
    }
    const orders = await prisma.salesOrder.findMany({
      where,
      orderBy: { updatedAt: 'desc' },
      include: { rep: { select: { username: true } }, customer: true, items: true }
    });
    res.json(orders);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/sales-orders/my', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const where = {};
    if (req.user && req.user.role === 'REP') {
      where.repId = req.user.id;
    }
    const statusFilter = String(req.query.status || '').trim().toUpperCase();
    if (statusFilter && statusFilter !== 'ALL') {
      where.status = statusFilter;
    }
    const orders = await prisma.salesOrder.findMany({
      where,
      orderBy: { updatedAt: 'desc' },
      include: { rep: { select: { username: true } }, customer: true, items: true },
      take: 80
    });
    res.json(orders);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/sales-orders/pending', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const where = { status: 'PENDING' };
    if (req.user && req.user.role === 'REP') {
      where.repId = req.user.id;
    }
    const orders = await prisma.salesOrder.findMany({
      where,
      orderBy: { createdAt: 'desc' },
      include: { rep: { select: { username: true } }, customer: true, items: true }
    });
    res.json(orders);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/sales-orders/approved', async (req, res) => {
  try {
    const isFactoryView = isSupervisorUser(req) || req.query.factoryView === '1';
    const where = isFactoryView
      ? { status: 'APPROVED', sentToFactory: true }
      : { status: { in: ['APPROVED', 'DISPATCHED'] } };
    if (req.user && req.user.role === 'REP') {
      where.repId = req.user.id;
    }
    const orders = await prisma.salesOrder.findMany({
      where,
      orderBy: { updatedAt: 'desc' },
      include: { rep: { select: { username: true } }, customer: true, items: true },
      take: 50 // Limit to recent approved
    });

    if (isFactoryView) {
      const productIds = [
        ...new Set(orders.flatMap((o) => o.items.map((i) => i.productId).filter(Boolean)))
      ];
      const products = productIds.length
        ? await prisma.product.findMany({
            where: { id: { in: productIds } },
            include: { factoryAlias: true }
          })
        : [];
      const productMap = new Map(products.map((p) => [p.id, p]));

      const factoryOrders = orders.map((order) => ({
        ...order,
        subtotal: null,
        items: order.items.map((item) => {
          const prod = item.productId ? productMap.get(item.productId) : null;
          return {
            ...item,
            productId: prod ? prod.id : item.productId,
            product: prod ? prod.name : item.product,
            unit: prod?.unit || 'Case',
            boxesPerCase: Math.max(1, parseInt(prod?.boxesPerCase || 1, 10)),
            rate: null,
            total: null
          };
        })
      }));
      return res.json(factoryOrders);
    }

    res.json(orders);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/sales-orders/:id/factory-view', async (req, res) => {
  try {
    const order = await prisma.salesOrder.findUnique({
      where: { id: parseInt(req.params.id) },
      include: { customer: true, items: true }
    });
    
    if (!order) return res.status(404).json({ error: 'Order not found' });
    
    const translatedItems = await Promise.all(order.items.map(async (item) => {
      if (!item.productId) return { ...item, rate: 0, total: 0 };
      const prod = await prisma.product.findUnique({
        where: { id: item.productId }
      });
      return {
        ...item,
        productId: prod ? prod.id : item.productId,
        product: prod ? prod.name : item.product,
        unit: prod?.unit || 'Case',
        boxesPerCase: Math.max(1, parseInt(prod?.boxesPerCase || 1, 10)),
        rate: 0,
        total: 0
      };
    }));
    
    res.json({
      ...order,
      subtotal: 0,
      items: translatedItems
    });
    
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/sales-orders', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const {
      id,
      customerId,
      newCustomerData,
      status,
      subtotal,
      discountPct,
      discountAmt,
      packingCharge,
      netTotal,
      notes,
      items
    } = req.body || {};

    if (!Array.isArray(items) || items.length === 0) {
      return res.status(400).json({ error: 'Add at least one item to the order.' });
    }

    const reqStatus = String(status || 'PENDING').trim().toUpperCase();
    const targetStatus = reqStatus === 'PROFORMA' ? 'PROFORMA' : 'PENDING';
    const repId = req.user.id;
    const parsedId = id ? parseInt(id, 10) : 0;

    const cleanSubtotal = Number(parseFloat(subtotal || 0).toFixed(2)) || 0;
    const cleanDiscPct = Number(parseFloat(discountPct || 0).toFixed(2)) || 0;
    const cleanDiscAmt = Number(parseFloat(discountAmt || 0).toFixed(2)) || 0;
    const cleanPacking = Number(parseFloat(packingCharge || 0).toFixed(2)) || 0;
    const computedNet = Number((cleanSubtotal - cleanDiscAmt + cleanPacking).toFixed(2));
    const cleanNetTotal = netTotal != null ? Number(parseFloat(netTotal).toFixed(2)) : computedNet;
    const cleanNotes = notes ? String(notes).trim() : null;

    const saved = await prisma.$transaction(async (tx) => {
      const itemPayload = items.map((item) => ({
        productId: item.productId ? parseInt(item.productId, 10) : null,
        product: String(item.product || '').trim(),
        qty: Math.max(1, parseInt(item.qty || 1, 10)),
        rate: Number(parseFloat(item.rate || 0).toFixed(2)) || 0,
        total: Number(parseFloat(item.total || 0).toFixed(2)) || 0
      }));

      if (parsedId > 0) {
        const existing = await tx.salesOrder.findUnique({ where: { id: parsedId } });
        if (!existing) throw new Error('Order not found.');
        if (req.user.role === 'REP' && existing.repId !== req.user.id) {
          throw new Error('You can only edit your own Proforma orders.');
        }
        if (existing.status !== 'PROFORMA' && req.user.role === 'REP') {
          throw new Error('Only Proforma orders can be edited by a Sales Rep.');
        }
        await tx.salesOrderItem.deleteMany({ where: { salesOrderId: parsedId } });
        const updated = await tx.salesOrder.update({
          where: { id: parsedId },
          data: {
            customerId: customerId ? parseInt(customerId, 10) : null,
            newCustomerData: newCustomerData || null,
            status: targetStatus,
            subtotal: cleanSubtotal,
            discountPct: cleanDiscPct,
            discountAmt: cleanDiscAmt,
            packingCharge: cleanPacking,
            netTotal: cleanNetTotal,
            notes: cleanNotes,
            items: { create: itemPayload }
          },
          include: { rep: { select: { username: true } }, customer: true, items: true }
        });
        await writeAuditLog(tx, req, {
          module: 'SalesOrder',
          action: targetStatus === 'PENDING' && existing.status === 'PROFORMA' ? 'CONFIRM' : 'UPDATE',
          recordId: updated.id,
          summary: `${targetStatus === 'PROFORMA' ? 'Updated Proforma' : 'Confirmed Order'} ${updated.orderNo || `SO-${updated.id}`} (₹${cleanNetTotal.toFixed(2)})`,
          afterData: { id: updated.id, orderNo: updated.orderNo, status: targetStatus, netTotal: cleanNetTotal }
        });
        return updated;
      }

      const created = await tx.salesOrder.create({
        data: {
          repId,
          customerId: customerId ? parseInt(customerId, 10) : null,
          newCustomerData: newCustomerData || null,
          status: targetStatus,
          subtotal: cleanSubtotal,
          discountPct: cleanDiscPct,
          discountAmt: cleanDiscAmt,
          packingCharge: cleanPacking,
          netTotal: cleanNetTotal,
          notes: cleanNotes,
          items: { create: itemPayload }
        }
      });
      const orderNo = `SO-${String(created.id).padStart(4, '0')}`;
      const finalOrder = await tx.salesOrder.update({
        where: { id: created.id },
        data: { orderNo },
        include: { rep: { select: { username: true } }, customer: true, items: true }
      });
      await writeAuditLog(tx, req, {
        module: 'SalesOrder',
        action: 'CREATE',
        recordId: finalOrder.id,
        summary: `Created ${targetStatus === 'PROFORMA' ? 'Proforma' : 'Confirmed Order'} ${orderNo} (₹${cleanNetTotal.toFixed(2)})`,
        afterData: { id: finalOrder.id, orderNo, status: targetStatus, netTotal: cleanNetTotal }
      });
      return finalOrder;
    });

    res.json(saved);
  } catch (err) {
    const code = err.message === 'Order not found.' ? 404 : 400;
    res.status(code).json({ error: err.message });
  }
});

app.post('/api/sales-orders/:id/confirm', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const orderId = parseInt(req.params.id, 10);
    const updated = await prisma.$transaction(async (tx) => {
      const existing = await tx.salesOrder.findUnique({ where: { id: orderId } });
      if (!existing) throw new Error('Order not found.');
      if (req.user.role === 'REP' && existing.repId !== req.user.id) {
        throw new Error('You can only confirm your own Proforma orders.');
      }
      if (existing.status !== 'PROFORMA') {
        throw new Error(`Order is already ${existing.status}.`);
      }
      const next = await tx.salesOrder.update({
        where: { id: orderId },
        data: { status: 'PENDING' },
        include: { rep: { select: { username: true } }, customer: true, items: true }
      });
      await writeAuditLog(tx, req, {
        module: 'SalesOrder',
        action: 'CONFIRM',
        recordId: next.id,
        summary: `Confirmed Proforma ${next.orderNo || `SO-${next.id}`} to Admin Confirmed Orders`,
        beforeData: { status: existing.status },
        afterData: { status: 'PENDING' }
      });
      return next;
    });
    res.json(updated);
  } catch (err) {
    const code = err.message === 'Order not found.' ? 404 : 400;
    res.status(code).json({ error: err.message });
  }
});

app.post('/api/sales-orders/:id/approve-customer', requireAdmin, async (req, res) => {
  try {
    const orderId = parseInt(req.params.id);
    const order = await prisma.salesOrder.findUnique({ where: { id: orderId } });
    if (!order || !order.newCustomerData) return res.status(400).json({ error: 'No new customer data in this order' });

    const customerData = typeof order.newCustomerData === 'string' ? JSON.parse(order.newCustomerData) : order.newCustomerData;
    
    const customer = await prisma.customer.create({
      data: {
        name: customerData.name,
        mobile: customerData.mobile || null,
        city: customerData.city || null,
        state: customerData.state || null,
        pincode: customerData.pincode || null,
        id_number: customerData.id_number || null,
        gstin: customerData.gstin || 'URP',
        repId: order.repId,
        status: 'Active'
      }
    });

    const updatedOrder = await prisma.salesOrder.update({
      where: { id: orderId },
      data: { customerId: customer.id, newCustomerData: null },
      include: { customer: true, items: true }
    });

    res.json(updatedOrder);
  } catch (err) {
      res.status(500).json({ error: err.message });
  }
});

app.post('/api/sales-orders/:id/link-customer', requireAdmin, async (req, res) => {
  try {
    const orderId = parseInt(req.params.id);
    const { customerId } = req.body;
    
    if (!customerId) return res.status(400).json({ error: 'Customer ID is required' });

    const updatedOrder = await prisma.salesOrder.update({
      where: { id: orderId },
      data: { customerId: parseInt(customerId), newCustomerData: null },
      include: { customer: true, items: true }
    });

    res.json(updatedOrder);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/sales-orders/:id/fulfillment', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const orderId = parseInt(req.params.id, 10);
    const order = await prisma.salesOrder.findUnique({
      where: { id: orderId },
      include: { rep: { select: { username: true } }, customer: true, items: true }
    });
    if (!order) return res.status(404).json({ error: 'Order not found.' });

    const [godowns, transporters, ledger, products] = await Promise.all([
      prisma.godown.findMany({ where: { status: 'Active' }, orderBy: { id: 'asc' } }),
      prisma.transporter.findMany({ where: { status: 'Active' }, orderBy: { name: 'asc' } }),
      prisma.stockLedger.findMany({ where: { qty: { gt: 0 } } }),
      prisma.product.findMany({
        where: { status: 'Active' },
        select: { id: true, name: true, type: true, factoryAliasId: true, boxesPerCase: true, rate: true }
      })
    ]);

    const prodById = new Map(products.map((p) => [p.id, p]));
    const prodByName = new Map(products.map((p) => [String(p.name).trim().toLowerCase(), p]));
    const invByName = new Map(
      products
        .filter((p) => String(p.type || '').toUpperCase() === 'FG')
        .map((p) => [String(p.name).trim().toLowerCase(), p])
    );
    const stockMap = new Map();
    for (const row of ledger) {
      const key = `${row.godownId}::${String(row.product).trim().toLowerCase()}`;
      stockMap.set(key, (stockMap.get(key) || 0) + Number(row.qty || 0));
    }

    const itemsWithStock = order.items.map((item) => {
      const rawProd = (item.productId && prodById.get(item.productId)) ||
        prodByName.get(String(item.product || '').trim().toLowerCase()) ||
        null;
      const invProd = (rawProd?.factoryAliasId && prodById.get(rawProd.factoryAliasId)) ||
        invByName.get(String(rawProd ? rawProd.name : item.product).trim().toLowerCase()) ||
        rawProd;
      const lookupName = String(invProd ? invProd.name : item.product).trim().toLowerCase();
      const godownStock = {};
      for (const g of godowns) {
        godownStock[String(g.id)] = stockMap.get(`${g.id}::${lookupName}`) || 0;
      }
      const orderedQty = Number(item.qty || 0);
      const dispatchedQty = Number(item.dispatchedQty || 0);
      return {
        ...item,
        productId: invProd ? invProd.id : item.productId,
        boxesPerCase: Math.max(1, parseInt(invProd?.boxesPerCase || rawProd?.boxesPerCase || 1, 10)),
        orderedQty,
        dispatchedQty,
        pendingQty: Math.max(0, orderedQty - dispatchedQty),
        godownStock
      };
    });

    res.json({
      order: { ...order, items: itemsWithStock },
      godowns: godowns.map((g) => ({ id: g.id, name: g.name })),
      transporters: transporters.map((t) => ({ id: t.id, name: t.name, city: t.city }))
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/sales-orders/:id/send-to-factory', requireAdmin, async (req, res) => {
  try {
    const orderId = parseInt(req.params.id, 10);
    const updated = await prisma.$transaction(async (tx) => {
      const existing = await tx.salesOrder.findUnique({ where: { id: orderId } });
      if (!existing) throw new Error('Order not found.');
      const next = await tx.salesOrder.update({
        where: { id: orderId },
        data: { status: 'APPROVED', sentToFactory: true },
        include: { rep: { select: { username: true } }, customer: true, items: true }
      });
      await writeAuditLog(tx, req, {
        module: 'SalesOrder',
        action: 'SEND_TO_FACTORY',
        recordId: next.id,
        summary: `Sent ${next.orderNo || `SO-${next.id}`} to Factory Orders for production/packing`,
        beforeData: { status: existing.status, sentToFactory: existing.sentToFactory },
        afterData: { status: 'APPROVED', sentToFactory: true }
      });
      return next;
    });
    res.json(updated);
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

app.post('/api/sales-orders/:id/status', requireAdmin, async (req, res) => {
  try {
    const { status } = req.body;
    const orderId = parseInt(req.params.id, 10);
    const order = await prisma.$transaction(async (tx) => {
      const existing = await tx.salesOrder.findUnique({ where: { id: orderId } });
      if (!existing) throw new Error('Order not found.');
      const updated = await tx.salesOrder.update({
        where: { id: orderId },
        data: { status }
      });
      await writeAuditLog(tx, req, {
        module: 'SalesOrder',
        action: status === 'APPROVED' ? 'APPROVE' : status === 'REJECTED' ? 'REJECT' : 'STATUS',
        recordId: updated.id,
        summary: `Changed ${updated.orderNo || `SO-${updated.id}`} status ${existing.status} -> ${status}`,
        beforeData: { status: existing.status },
        afterData: { status }
      });
      return updated;
    });
    res.json(order);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// ============================================================================
// Stage 2: Inner Box Packing & Master Carton Sealing (Supervisor + Admin)
// Stage 3: Factory Dispatch to Own Godown / Transporter (Supervisor + Admin)
// Zero-rupee secrecy enforced for Supervisor on all responses.
// ============================================================================

async function ensureFactoryReadyGodown(tx) {
  let godown = await tx.godown.findFirst({
    where: { name: { equals: 'Factory Ready Stock', mode: 'insensitive' } }
  });
  if (!godown) {
    godown = await tx.godown.create({ data: { name: 'Factory Ready Stock' } });
  }
  return godown;
}

async function adjustStockLedgerCartons(
  tx,
  { godownId, productId, productName, deltaCartons, unitRate = null }
) {
  let resolvedRate = unitRate !== null ? parseFloat(unitRate || 0) : null;
  if (resolvedRate === null && productId) {
    const prod = await tx.product.findUnique({
      where: { id: productId },
      select: { rate: true }
    });
    resolvedRate = parseFloat(prod?.rate || 0);
  }
  const safeRate = Number.isFinite(resolvedRate) && resolvedRate > 0 ? resolvedRate : 0;

  const existing = await tx.stockLedger.findUnique({
    where: { godownId_product: { godownId, product: productName } }
  });
  if (existing) {
    const nextQty = existing.qty + deltaCartons;
    if (nextQty < 0) {
      throw new Error(`Insufficient stock for ${productName}. Available: ${existing.qty} cartons.`);
    }
    const existingAvg = parseFloat(existing.avgRate || 0) || safeRate;
    const effectiveUnitRate = deltaCartons >= 0 ? (safeRate || existingAvg) : (existingAvg || safeRate);
    const nextValue = Math.max(0, parseFloat(existing.value || 0) + deltaCartons * effectiveUnitRate);
    const nextAvg = nextQty > 0 ? nextValue / nextQty : 0;
    return tx.stockLedger.update({
      where: { id: existing.id },
      data: {
        qty: nextQty,
        value: Number(nextValue.toFixed(2)),
        avgRate: Number(nextAvg.toFixed(2)),
        productId: existing.productId || productId || null
      }
    });
  } else {
    if (deltaCartons < 0) {
      throw new Error(`Insufficient stock for ${productName}. Available: 0 cartons.`);
    }
    const initValue = deltaCartons * safeRate;
    return tx.stockLedger.create({
      data: {
        godownId,
        productId: productId || null,
        product: productName,
        qty: deltaCartons,
        value: Number(initValue.toFixed(2)),
        avgRate: Number(safeRate.toFixed(2))
      }
    });
  }
}

async function assertTapeProductionCoversPacked(tx) {
  const { tapeWips, statsByWipId } = await computeTapeWipBalances(tx);
  for (const wip of tapeWips) {
    const st = statsByWipId.get(wip.id);
    if (!st) continue;
    const consumed = st.packedGood + st.damaged;
    if (consumed > st.produced) {
      throw new Error(
        `Cannot reduce Tape production of "${wip.name}" to ${st.produced} units because ${consumed} units have already been packed into inner boxes. Reverse the packing entry first.`
      );
    }
  }
}

async function computeTapeWipBalances(db) {
  const tapeWips = await db.product.findMany({
    where: {
      type: 'WIP',
      status: 'Active',
      category: { equals: 'TAPE', mode: 'insensitive' }
    },
    orderBy: [{ subCategory: 'asc' }, { id: 'asc' }]
  });

  if (tapeWips.length === 0) {
    return { tapeWips: [], statsByWipId: new Map() };
  }

  const wipByLowerName = new Map(
    tapeWips.map((w) => [String(w.name).trim().toLowerCase(), w])
  );
  const statsByWipId = new Map(
    tapeWips.map((w) => [w.id, { produced: 0, packedGood: 0, damaged: 0, unpacked: 0 }])
  );

  // 1. Sum saved DailyProductionItem quantities strictly for Tape department workers
  const tapeProdItems = await db.dailyProductionItem.findMany({
    where: {
      dailyProduction: {
        employee: {
          role: { contains: 'tape', mode: 'insensitive' }
        }
      }
    },
    select: { itemName: true, quantity: true }
  });

  for (const row of tapeProdItems) {
    const key = String(row.itemName || '').trim().toLowerCase();
    const wip = wipByLowerName.get(key);
    if (!wip) continue;
    const stat = statsByWipId.get(wip.id);
    stat.produced += Number(row.quantity || 0);
  }

  // 2. Subtract all INNER_BOX packing entries linked via finished product.factoryAliasId
  const innerEntries = await db.packingEntry.findMany({
    where: { entryType: 'INNER_BOX' },
    select: {
      innerBoxesPacked: true,
      damagedBoxes: true,
      product: { select: { factoryAliasId: true } }
    }
  });

  for (const entry of innerEntries) {
    const wipId = entry.product?.factoryAliasId;
    if (!wipId || !statsByWipId.has(wipId)) continue;
    const stat = statsByWipId.get(wipId);
    stat.packedGood += Number(entry.innerBoxesPacked || 0);
    stat.damaged += Number(entry.damagedBoxes || 0);
  }

  for (const stat of statsByWipId.values()) {
    stat.unpacked = Math.max(0, stat.produced - (stat.packedGood + stat.damaged));
  }

  return { tapeWips, statsByWipId };
}

app.get('/api/packing/summary', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'packing', 'view');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const [products, godowns, ledger, recentEntries, tapePool] = await Promise.all([
      prisma.product.findMany({
        where: { type: 'FG', status: 'Active' },
        include: {
          factoryAlias: { select: { id: true, code: true, name: true, subCategory: true } },
          packingBalance: true
        },
        orderBy: [{ category: 'asc' }, { subCategory: 'asc' }, { code: 'asc' }]
      }),
      prisma.godown.findMany({ where: { status: 'Active' }, orderBy: { id: 'asc' } }),
      prisma.stockLedger.findMany({ include: { godown: true } }),
      prisma.packingEntry.findMany({
        include: {
          product: {
            select: {
              id: true,
              code: true,
              name: true,
              subCategory: true,
              factoryAlias: { select: { id: true, code: true, name: true } }
            }
          }
        },
        orderBy: [{ date: 'desc' }, { id: 'desc' }],
        take: 50
      }),
      computeTapeWipBalances(prisma)
    ]);

    const factoryGodown = godowns.find(
      (g) => String(g.name).trim().toLowerCase() === 'factory ready stock'
    );

    const stockByProdName = new Map();
    for (const row of ledger) {
      const key = String(row.product || '').trim().toLowerCase();
      if (!stockByProdName.has(key)) stockByProdName.set(key, {});
      stockByProdName.get(key)[row.godown.name] = row.qty;
    }

    const summaryProducts = products.map((p) => {
      const boxesPerCase = Math.max(1, parseInt(p.boxesPerCase || 1, 10));
      const looseInnerBoxes = p.packingBalance?.looseInnerBoxes || 0;
      const godownCartons = stockByProdName.get(String(p.name).trim().toLowerCase()) || {};
      const factoryCartons = factoryGodown ? (godownCartons[factoryGodown.name] || 0) : 0;
      const totalCartons = Object.values(godownCartons).reduce((sum, q) => sum + Number(q || 0), 0);
      const readyToSealCartons = Math.floor(looseInnerBoxes / boxesPerCase);
      const remainder = looseInnerBoxes % boxesPerCase;
      const neededForNextCarton = remainder === 0 ? boxesPerCase : boxesPerCase - remainder;

      return {
        id: p.id,
        code: p.code,
        name: p.name,
        category: p.category,
        subCategory: p.subCategory,
        boxesPerCase,
        unit: p.unit || 'Case',
        packUnit: p.pack_unit || 'Box',
        wipProductId: p.factoryAlias?.id || null,
        wipCode: p.factoryAlias?.code || null,
        wipName: p.factoryAlias?.name || null,
        looseInnerBoxes,
        factoryCartons,
        godownCartons,
        totalCartons,
        readyToSealCartons,
        neededForNextCarton
      };
    });

    const stylesByWipId = new Map();
    for (const sp of summaryProducts) {
      if (!sp.wipProductId) continue;
      if (!stylesByWipId.has(sp.wipProductId)) {
        stylesByWipId.set(sp.wipProductId, []);
      }
      stylesByWipId.get(sp.wipProductId).push({
        id: sp.id,
        code: sp.code,
        name: sp.name,
        subCategory: sp.subCategory,
        boxesPerCase: sp.boxesPerCase,
        looseInnerBoxes: sp.looseInnerBoxes,
        factoryCartons: sp.factoryCartons
      });
    }

    const tapeQueue = tapePool.tapeWips.map((wip) => {
      const stat = tapePool.statsByWipId.get(wip.id) || {
        produced: 0,
        packedGood: 0,
        damaged: 0,
        unpacked: 0
      };
      return {
        wipId: wip.id,
        wipCode: wip.code,
        wipName: wip.name,
        subCategory: wip.subCategory,
        totalProducedUnits: stat.produced,
        totalPackedUnits: stat.packedGood,
        totalDamagedUnits: stat.damaged,
        unpackedUnits: stat.unpacked,
        styleOptions: stylesByWipId.get(wip.id) || []
      };
    });

    res.json({
      factoryGodownId: factoryGodown?.id || null,
      godowns: godowns.map((g) => ({ id: g.id, name: g.name })),
      tapeQueue,
      products: summaryProducts,
      recentEntries: recentEntries.map((e) => ({
        id: e.id,
        date: e.date,
        entryType: e.entryType,
        productId: e.productId,
        productCode: e.product?.code || '',
        productName: e.product?.name || '',
        wipName: e.product?.factoryAlias?.name || null,
        subCategory: e.product?.subCategory || null,
        innerBoxesPacked: e.innerBoxesPacked,
        damagedBoxes: e.damagedBoxes,
        masterCartonsSealed: e.masterCartonsSealed,
        boxesPerCase: e.boxesPerCase,
        innerBoxesConsumed: e.innerBoxesConsumed,
        looseRemainingAfter: e.looseRemainingAfter,
        targetGodownName: e.targetGodownName,
        remarks: e.remarks,
        createdBy: e.createdBy,
        createdAt: e.createdAt
      }))
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/packing/inner-boxes', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'packing', 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const { date, productId, innerBoxesPacked, damagedBoxes = 0, autoSealCartons = false, remarks } = req.body || {};
    const prodId = parseInt(productId, 10);
    const packedQty = parseInt(innerBoxesPacked, 10);
    const damagedQty = Math.max(0, parseInt(damagedBoxes || 0, 10));

    if (!Number.isFinite(prodId) || !Number.isFinite(packedQty) || packedQty <= 0) {
      return res.status(400).json({ error: 'Valid packing style and inner box quantity (> 0) are required.' });
    }

    const entryDate = date ? normalizeUtcDate(date) : normalizeUtcDate(new Date());
    const isoDate = toIsoDateOnly(entryDate);

    const result = await prisma.$transaction(async (tx) => {
      const product = await tx.product.findUnique({
        where: { id: prodId },
        include: { factoryAlias: true }
      });
      if (!product) throw new Error('Packing style product not found.');
      const boxesPerCase = Math.max(1, parseInt(product.boxesPerCase || 1, 10));

      // Enforce Tape production pool availability (1 Tape unit = 1 Inner Box)
      let unpackedRemainingAfter = null;
      if (product.factoryAliasId) {
        const { statsByWipId } = await computeTapeWipBalances(tx);
        const stat = statsByWipId.get(product.factoryAliasId);
        if (stat) {
          const requestedFromTape = packedQty + damagedQty;
          if (requestedFromTape > stat.unpacked) {
            const wipLabel = product.factoryAlias?.name || 'Tape item';
            throw new Error(
              `Cannot pack ${requestedFromTape} units of Tape item "${wipLabel}". Only ${stat.unpacked} unpacked units are available from saved Tape production.`
            );
          }
          unpackedRemainingAfter = stat.unpacked - requestedFromTape;
        }
      }

      const prevBalance = await tx.packingBalance.upsert({
        where: { productId: prodId },
        update: {},
        create: { productId: prodId, looseInnerBoxes: 0 }
      });

      const looseAfterInner = prevBalance.looseInnerBoxes + packedQty;
      let finalLoose = looseAfterInner;
      let sealedCartons = 0;
      let consumedBoxes = 0;
      let targetGodownName = null;

      await tx.packingBalance.update({
        where: { productId: prodId },
        data: { looseInnerBoxes: looseAfterInner }
      });

      const innerEntry = await tx.packingEntry.create({
        data: {
          date: entryDate,
          entryType: 'INNER_BOX',
          productId: prodId,
          innerBoxesPacked: packedQty,
          damagedBoxes: damagedQty,
          boxesPerCase,
          looseRemainingAfter: looseAfterInner,
          remarks: remarks ? String(remarks).trim() : null,
          createdBy: req.user?.username || 'unknown'
        }
      });

      await writeAuditLog(tx, req, {
        module: 'packing',
        action: 'CREATE',
        recordId: innerEntry.id,
        targetDate: isoDate,
        summary: `Inner packed ${packedQty} boxes${product.factoryAlias?.name ? ` from Tape "${product.factoryAlias.name}"` : ''} into ${product.name}${damagedQty > 0 ? ` (${damagedQty} damaged)` : ''} — Loose balance: ${looseAfterInner}`,
        beforeData: {
          wipItem: product.factoryAlias?.name || null,
          productName: product.name,
          looseInnerBoxes: prevBalance.looseInnerBoxes
        },
        afterData: {
          wipItem: product.factoryAlias?.name || null,
          productName: product.name,
          innerBoxesPacked: packedQty,
          damagedBoxes: damagedQty,
          looseInnerBoxes: looseAfterInner,
          unpackedTapeRemaining: unpackedRemainingAfter
        }
      });

      let cartonEntry = null;
      if (autoSealCartons && looseAfterInner >= boxesPerCase) {
        sealedCartons = Math.floor(looseAfterInner / boxesPerCase);
        consumedBoxes = sealedCartons * boxesPerCase;
        finalLoose = looseAfterInner - consumedBoxes;

        const factoryGodown = await ensureFactoryReadyGodown(tx);
        targetGodownName = factoryGodown.name;

        await tx.packingBalance.update({
          where: { productId: prodId },
          data: { looseInnerBoxes: finalLoose }
        });

        await adjustStockLedgerCartons(tx, {
          godownId: factoryGodown.id,
          productId: prodId,
          productName: product.name,
          deltaCartons: sealedCartons
        });

        cartonEntry = await tx.packingEntry.create({
          data: {
            date: entryDate,
            entryType: 'MASTER_CARTON',
            productId: prodId,
            masterCartonsSealed: sealedCartons,
            boxesPerCase,
            innerBoxesConsumed: consumedBoxes,
            looseRemainingAfter: finalLoose,
            targetGodownId: factoryGodown.id,
            targetGodownName: factoryGodown.name,
            remarks: remarks ? String(remarks).trim() : 'Auto-sealed during inner packing',
            createdBy: req.user?.username || 'unknown'
          }
        });

        await writeAuditLog(tx, req, {
          module: 'packing',
          action: 'CREATE',
          recordId: cartonEntry.id,
          targetDate: isoDate,
          summary: `Sealed ${sealedCartons} Master Cartons (${consumedBoxes} boxes @ ${boxesPerCase}/case) of ${product.name} -> ${factoryGodown.name} (${finalLoose} loose left)`,
          beforeData: { productName: product.name, looseInnerBoxes: looseAfterInner },
          afterData: { productName: product.name, masterCartonsSealed: sealedCartons, innerBoxesConsumed: consumedBoxes, looseInnerBoxes: finalLoose, targetGodown: factoryGodown.name }
        });
      }

      return {
        innerEntry,
        cartonEntry,
        wipName: product.factoryAlias?.name || null,
        unpackedTapeRemaining: unpackedRemainingAfter,
        productName: product.name,
        boxesPerCase,
        sealedCartons,
        consumedBoxes,
        looseRemainingAfter: finalLoose,
        targetGodownName
      };
    });

    res.json(result);
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

app.post('/api/packing/master-cartons', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'packing', 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const { date, productId, masterCartonsSealed, targetGodownId, remarks } = req.body || {};
    const prodId = parseInt(productId, 10);
    const cartonsQty = parseInt(masterCartonsSealed, 10);

    if (!Number.isFinite(prodId) || !Number.isFinite(cartonsQty) || cartonsQty <= 0) {
      return res.status(400).json({ error: 'Valid product and Master Carton count (> 0) are required.' });
    }

    const entryDate = date ? normalizeUtcDate(date) : normalizeUtcDate(new Date());
    const isoDate = toIsoDateOnly(entryDate);

    const result = await prisma.$transaction(async (tx) => {
      const product = await tx.product.findUnique({ where: { id: prodId } });
      if (!product) throw new Error('Finished product not found.');
      const boxesPerCase = Math.max(1, parseInt(product.boxesPerCase || 1, 10));

      const prevBalance = await tx.packingBalance.upsert({
        where: { productId: prodId },
        update: {},
        create: { productId: prodId, looseInnerBoxes: 0 }
      });

      const consumedBoxes = cartonsQty * boxesPerCase;
      if (consumedBoxes > prevBalance.looseInnerBoxes) {
        const maxCartons = Math.floor(prevBalance.looseInnerBoxes / boxesPerCase);
        throw new Error(
          `Not enough loose inner boxes for ${product.name}. Need ${consumedBoxes} boxes, have ${prevBalance.looseInnerBoxes} (max ${maxCartons} cartons).`
        );
      }

      const targetGodown = targetGodownId
        ? await tx.godown.findUnique({ where: { id: parseInt(targetGodownId, 10) } })
        : await ensureFactoryReadyGodown(tx);
      if (!targetGodown) throw new Error('Target godown not found.');

      const remainingLoose = prevBalance.looseInnerBoxes - consumedBoxes;

      await tx.packingBalance.update({
        where: { productId: prodId },
        data: { looseInnerBoxes: remainingLoose }
      });

      await adjustStockLedgerCartons(tx, {
        godownId: targetGodown.id,
        productId: prodId,
        productName: product.name,
        deltaCartons: cartonsQty
      });

      const entry = await tx.packingEntry.create({
        data: {
          date: entryDate,
          entryType: 'MASTER_CARTON',
          productId: prodId,
          masterCartonsSealed: cartonsQty,
          boxesPerCase,
          innerBoxesConsumed: consumedBoxes,
          looseRemainingAfter: remainingLoose,
          targetGodownId: targetGodown.id,
          targetGodownName: targetGodown.name,
          remarks: remarks ? String(remarks).trim() : null,
          createdBy: req.user?.username || 'unknown'
        }
      });

      await writeAuditLog(tx, req, {
        module: 'packing',
        action: 'CREATE',
        recordId: entry.id,
        targetDate: isoDate,
        summary: `Sealed ${cartonsQty} Master Cartons (${consumedBoxes} boxes @ ${boxesPerCase}/case) of ${product.name} -> ${targetGodown.name} (${remainingLoose} loose left)`,
        beforeData: { productName: product.name, looseInnerBoxes: prevBalance.looseInnerBoxes },
        afterData: { productName: product.name, masterCartonsSealed: cartonsQty, innerBoxesConsumed: consumedBoxes, looseInnerBoxes: remainingLoose, targetGodown: targetGodown.name }
      });

      return {
        entry,
        productName: product.name,
        boxesPerCase,
        sealedCartons: cartonsQty,
        consumedBoxes,
        looseRemainingAfter: remainingLoose,
        targetGodownName: targetGodown.name
      };
    });

    res.json(result);
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

app.post('/api/packing/opening-balance', requireAdmin, async (req, res) => {
  try {
    const { date, productId, looseBoxes, remarks } = req.body || {};
    const prodId = parseInt(productId, 10);
    const addQty = parseInt(looseBoxes, 10);
    if (!Number.isFinite(prodId) || !Number.isFinite(addQty) || addQty <= 0) {
      return res.status(400).json({ error: 'Select a finished box style and enter opening loose boxes (> 0).' });
    }
    const entryDate = date ? normalizeUtcDate(date) : normalizeUtcDate(new Date());
    const isoDate = toIsoDateOnly(entryDate);

    const result = await prisma.$transaction(async (tx) => {
      const product = await tx.product.findUnique({ where: { id: prodId } });
      if (!product) throw new Error('Finished box style not found.');
      const boxesPerCase = Math.max(1, parseInt(product.boxesPerCase || 1, 10));

      const prevBalance = await tx.packingBalance.upsert({
        where: { productId: prodId },
        update: {},
        create: { productId: prodId, looseInnerBoxes: 0 }
      });

      const nextLoose = prevBalance.looseInnerBoxes + addQty;
      await tx.packingBalance.update({
        where: { productId: prodId },
        data: { looseInnerBoxes: nextLoose }
      });

      const entry = await tx.packingEntry.create({
        data: {
          date: entryDate,
          entryType: 'OPENING_LOOSE',
          productId: prodId,
          innerBoxesPacked: addQty,
          damagedBoxes: 0,
          boxesPerCase,
          looseRemainingAfter: nextLoose,
          remarks: remarks ? String(remarks).trim() : 'Opening floor loose inner boxes',
          createdBy: req.user?.username || 'admin'
        }
      });

      await writeAuditLog(tx, req, {
        module: 'packing',
        action: 'CREATE',
        recordId: entry.id,
        targetDate: isoDate,
        summary: `Opening loose balance +${addQty} boxes added to ${product.name} — Loose balance: ${nextLoose} (does not affect Tape payroll)`,
        beforeData: { productName: product.name, looseInnerBoxes: prevBalance.looseInnerBoxes },
        afterData: { productName: product.name, entryType: 'OPENING_LOOSE', addedLooseBoxes: addQty, looseInnerBoxes: nextLoose }
      });

      return { entry, productName: product.name, looseRemainingAfter: nextLoose };
    });

    res.json(result);
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

app.delete('/api/packing/entries/:id', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'packing', 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const entryId = parseInt(req.params.id, 10);
    if (!Number.isFinite(entryId)) return res.status(400).json({ error: 'Invalid packing entry ID.' });

    const result = await prisma.$transaction(async (tx) => {
      const entry = await tx.packingEntry.findUnique({
        where: { id: entryId },
        include: { product: { include: { factoryAlias: true } } }
      });
      if (!entry) throw new Error('Packing entry not found.');

      const prod = entry.product;
      const balance = await tx.packingBalance.upsert({
        where: { productId: entry.productId },
        update: {},
        create: { productId: entry.productId, looseInnerBoxes: 0 }
      });

      if (entry.entryType === 'MASTER_CARTON') {
        const godown = entry.targetGodownId
          ? await tx.godown.findUnique({ where: { id: entry.targetGodownId } })
          : await ensureFactoryReadyGodown(tx);
        if (!godown) throw new Error('Target godown not found to reverse Master Cartons.');

        await adjustStockLedgerCartons(tx, {
          godownId: godown.id,
          productId: prod.id,
          productName: prod.name,
          deltaCartons: -entry.masterCartonsSealed
        });

        const nextLoose = balance.looseInnerBoxes + entry.innerBoxesConsumed;
        await tx.packingBalance.update({
          where: { productId: prod.id },
          data: { looseInnerBoxes: nextLoose }
        });

        await tx.packingEntry.delete({ where: { id: entry.id } });

        await writeAuditLog(tx, req, {
          module: 'packing',
          action: 'DELETE',
          recordId: entry.id,
          targetDate: toIsoDateOnly(entry.date),
          summary: `Reversed ${entry.masterCartonsSealed} sealed Master Cartons of ${prod.name} from ${godown.name} (+${entry.innerBoxesConsumed} boxes restored to loose balance: ${nextLoose})`,
          beforeData: { entryType: entry.entryType, productName: prod.name, masterCartonsSealed: entry.masterCartonsSealed, looseInnerBoxes: balance.looseInnerBoxes },
          afterData: { productName: prod.name, looseInnerBoxes: nextLoose }
        });

        return { reversedId: entry.id, looseRemainingAfter: nextLoose };
      } else {
        // INNER_BOX or OPENING_LOOSE
        if (balance.looseInnerBoxes < entry.innerBoxesPacked) {
          throw new Error(
            `Cannot reverse ${entry.innerBoxesPacked} inner boxes of ${prod.name} because some have already been sealed into Master Cartons (current loose balance: ${balance.looseInnerBoxes}). Reverse the Master Carton sealing entry first.`
          );
        }
        const nextLoose = balance.looseInnerBoxes - entry.innerBoxesPacked;
        await tx.packingBalance.update({
          where: { productId: prod.id },
          data: { looseInnerBoxes: nextLoose }
        });

        await tx.packingEntry.delete({ where: { id: entry.id } });

        await writeAuditLog(tx, req, {
          module: 'packing',
          action: 'DELETE',
          recordId: entry.id,
          targetDate: toIsoDateOnly(entry.date),
          summary: `Reversed ${entry.entryType === 'OPENING_LOOSE' ? 'Opening Loose' : 'Inner Packing'} of ${entry.innerBoxesPacked} boxes (${prod.name}) — Loose balance: ${nextLoose}`,
          beforeData: { entryType: entry.entryType, productName: prod.name, innerBoxesPacked: entry.innerBoxesPacked, damagedBoxes: entry.damagedBoxes, looseInnerBoxes: balance.looseInnerBoxes },
          afterData: { productName: prod.name, looseInnerBoxes: nextLoose }
        });

        return { reversedId: entry.id, looseRemainingAfter: nextLoose };
      }
    });

    res.json(result);
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

app.get('/api/factory-dispatches', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'dispatch', 'view');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const [dispatches, godowns, transporters, customers, vehicles, products, ledger] = await Promise.all([
      prisma.factoryDispatch.findMany({
        include: { items: true },
        orderBy: [{ date: 'desc' }, { id: 'desc' }],
        take: 60
      }),
      prisma.godown.findMany({ where: { status: 'Active' }, orderBy: { id: 'asc' } }),
      prisma.transporter.findMany({ where: { status: 'Active' }, orderBy: { name: 'asc' } }),
      prisma.customer.findMany({
        where: { status: 'Active' },
        select: { id: true, name: true, city: true, state: true },
        orderBy: { name: 'asc' }
      }),
      prisma.vehicle.findMany({ orderBy: { no: 'asc' } }),
      prisma.product.findMany({
        where: { type: 'FG', status: 'Active' },
        select: { id: true, code: true, name: true, subCategory: true, boxesPerCase: true }
      }),
      prisma.stockLedger.findMany({ where: { qty: { gt: 0 } } })
    ]);

    const prodByName = new Map(products.map((p) => [String(p.name).trim().toLowerCase(), p]));
    const stockByGodown = {};
    for (const g of godowns) {
      stockByGodown[String(g.id)] = [];
    }
    for (const row of ledger) {
      const prod = prodByName.get(String(row.product).trim().toLowerCase());
      if (!prod) continue;
      const gKey = String(row.godownId);
      if (!stockByGodown[gKey]) stockByGodown[gKey] = [];
      stockByGodown[gKey].push({
        productId: prod.id,
        code: prod.code,
        name: prod.name,
        subCategory: prod.subCategory,
        boxesPerCase: Math.max(1, parseInt(prod.boxesPerCase || 1, 10)),
        availableCartons: row.qty
      });
    }

    const sanitizedDispatches = isSupervisorUser(req)
      ? dispatches.map((d) => ({
          ...d,
          estimateNo: null,
          discountPct: null,
          discountAmt: null,
          packingCharge: null,
          lorryCharge: null,
          estimateSubtotal: null,
          estimateTotal: null,
          items: (d.items || []).map((it) => ({ ...it, rate: null, amount: null }))
        }))
      : dispatches;

    res.json({
      dispatches: sanitizedDispatches,
      godowns: godowns.map((g) => ({ id: g.id, name: g.name })),
      transporters: transporters.map((t) => ({ id: t.id, name: t.name, city: t.city })),
      customers: customers.map((c) => ({ id: c.id, name: c.name, city: c.city, state: c.state })),
      vehicles: vehicles.map((v) => ({ id: v.id, no: v.no, name: v.name, drivers: v.drivers || [] })),
      stockByGodown
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/factory-dispatches', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'dispatch', 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const {
      date,
      destinationType,
      salesOrderId,
      fromGodownId,
      toGodownId,
      transporterId,
      transporterName,
      customerId,
      customerName,
      lrNumber,
      vehicleNo,
      driverName,
      remarks,
      discountPct,
      packingCharge,
      lorryCharge,
      items
    } = req.body || {};

    const cleanDestType = String(destinationType || '').trim().toUpperCase();
    if (cleanDestType !== 'GODOWN' && cleanDestType !== 'TRANSPORTER') {
      return res.status(400).json({ error: 'Destination type must be GODOWN or TRANSPORTER.' });
    }
    if (!Array.isArray(items) || items.length === 0) {
      return res.status(400).json({ error: 'Add at least one finished product to dispatch.' });
    }

    const srcGodownId = parseInt(fromGodownId, 10);
    if (!Number.isFinite(srcGodownId)) {
      return res.status(400).json({ error: 'Source godown is required.' });
    }

    const entryDate = date ? normalizeUtcDate(date) : normalizeUtcDate(new Date());
    const isoDate = toIsoDateOnly(entryDate);

    const created = await prisma.$transaction(async (tx) => {
      const fromGodown = await tx.godown.findUnique({ where: { id: srcGodownId } });
      if (!fromGodown) throw new Error('Source godown not found.');

      let destGodown = null;
      let resolvedTransporterId = null;
      let resolvedTransporterName = null;
      let resolvedCustomerId = customerId ? parseInt(customerId, 10) : null;
      let resolvedCustomerName = null;

      const parsedOrderId = salesOrderId ? parseInt(salesOrderId, 10) : null;
      let linkedOrder = null;
      if (parsedOrderId && Number.isFinite(parsedOrderId)) {
        linkedOrder = await tx.salesOrder.findUnique({
          where: { id: parsedOrderId },
          include: { customer: true, items: true }
        });
        if (!linkedOrder) throw new Error('Linked sales order not found.');
        if (!resolvedCustomerId && linkedOrder.customerId) {
          resolvedCustomerId = linkedOrder.customerId;
        }
      }

      if (cleanDestType === 'GODOWN') {
        const destId = parseInt(toGodownId, 10);
        if (!Number.isFinite(destId) || destId === srcGodownId) {
          throw new Error('Select a different destination godown.');
        }
        destGodown = await tx.godown.findUnique({ where: { id: destId } });
        if (!destGodown) throw new Error('Destination godown not found.');
      } else {
        if (resolvedCustomerId) {
          const cust = await tx.customer.findUnique({
            where: { id: resolvedCustomerId },
            select: { name: true, city: true }
          });
          if (cust) {
            resolvedCustomerName = cust.city ? `${cust.name} (${cust.city})` : cust.name;
          }
        }
        if (!resolvedCustomerName) {
          resolvedCustomerName = String(customerName || '').trim();
        }
        if (!resolvedCustomerName) {
          throw new Error('Consignee (Customer) is required for Transporter dispatch.');
        }

        if (transporterId) {
          const t = await tx.transporter.findUnique({ where: { id: parseInt(transporterId, 10) } });
          if (t) {
            resolvedTransporterId = t.id;
            resolvedTransporterName = t.name;
          }
        }
        if (!resolvedTransporterName) {
          resolvedTransporterName = String(transporterName || '').trim();
        }
        if (!resolvedTransporterName) {
          throw new Error('Transporter name is required.');
        }
      }

      const orderRateByProdId = new Map();
      if (linkedOrder) {
        for (const oi of linkedOrder.items) {
          if (oi.productId) {
            orderRateByProdId.set(oi.productId, Number(oi.rate || 0));
          }
        }
      }
      const customerPrices = resolvedCustomerId
        ? await tx.customerPrice.findMany({ where: { customerId: resolvedCustomerId } })
        : [];
      const custRateByProdId = new Map(customerPrices.map((cp) => [cp.productId, Number(cp.rate || 0)]));

      // Resolve and validate every item against StockLedger
      const resolvedItems = [];
      let totalCartons = 0;
      let totalBoxes = 0;
      let estimateSubtotal = 0;

      for (const raw of items) {
        const pId = parseInt(raw.productId, 10);
        const cartons = parseInt(raw.cartons, 10);
        if (!Number.isFinite(pId) || !Number.isFinite(cartons) || cartons <= 0) {
          throw new Error('Every dispatch row must have a valid product and carton count (> 0).');
        }
        const prod = await tx.product.findUnique({ where: { id: pId } });
        if (!prod) throw new Error(`Product #${pId} not found.`);

        const boxesPerCase = Math.max(1, parseInt(prod.boxesPerCase || 1, 10));
        const rowBoxes = cartons * boxesPerCase;
        const prodRate = parseFloat(prod.rate || 0);
        const rawRate = raw.rate != null ? parseFloat(raw.rate) : null;
        const effectiveRate = cleanDestType === 'TRANSPORTER'
          ? (Number.isFinite(rawRate) && rawRate > 0
              ? rawRate
              : (orderRateByProdId.get(prod.id) || custRateByProdId.get(prod.id) || prodRate))
          : 0;
        const rowAmount = cleanDestType === 'TRANSPORTER'
          ? Number((rowBoxes * effectiveRate).toFixed(2))
          : 0;

        await adjustStockLedgerCartons(tx, {
          godownId: fromGodown.id,
          productId: prod.id,
          productName: prod.name,
          deltaCartons: -cartons,
          unitRate: prodRate
        });

        if (cleanDestType === 'GODOWN' && destGodown) {
          await adjustStockLedgerCartons(tx, {
            godownId: destGodown.id,
            productId: prod.id,
            productName: prod.name,
            deltaCartons: cartons,
            unitRate: prodRate
          });
        }

        totalCartons += cartons;
        totalBoxes += rowBoxes;
        estimateSubtotal += rowAmount;
        resolvedItems.push({
          productId: prod.id,
          productName: prod.name,
          subCategory: prod.subCategory || null,
          cartons,
          boxesPerCase,
          totalBoxes: rowBoxes,
          rate: Number(effectiveRate.toFixed(2)),
          amount: rowAmount
        });
      }

      const cleanDiscPct = cleanDestType === 'TRANSPORTER'
        ? Number(parseFloat(discountPct != null ? discountPct : (linkedOrder?.discountPct || 0)).toFixed(2)) || 0
        : 0;
      const cleanDiscAmt = Number((estimateSubtotal * (cleanDiscPct / 100)).toFixed(2));
      const cleanPacking = cleanDestType === 'TRANSPORTER'
        ? Number(parseFloat(packingCharge || 0).toFixed(2)) || 0
        : 0;
      const cleanLorry = cleanDestType === 'TRANSPORTER'
        ? Number(parseFloat(lorryCharge || 0).toFixed(2)) || 0
        : 0;
      const cleanEstSubtotal = Number(estimateSubtotal.toFixed(2));
      const cleanEstTotal = cleanDestType === 'TRANSPORTER'
        ? Number(Math.max(0, cleanEstSubtotal - cleanDiscAmt + cleanPacking + cleanLorry).toFixed(2))
        : 0;

      // Collision-proof Challan No generated directly from auto-increment ID
      const tempNo = `DC-TMP-${Date.now()}-${Math.floor(Math.random() * 10000)}`;
      const inserted = await tx.factoryDispatch.create({
        data: {
          challanNo: tempNo,
          date: entryDate,
          destinationType: cleanDestType,
          salesOrderId: linkedOrder ? linkedOrder.id : null,
          customerId: resolvedCustomerId,
          fromGodownId: fromGodown.id,
          fromGodownName: fromGodown.name,
          toGodownId: destGodown?.id || null,
          toGodownName: destGodown?.name || null,
          transporterId: resolvedTransporterId,
          transporterName: resolvedTransporterName,
          customerName: resolvedCustomerName,
          lrNumber: lrNumber ? String(lrNumber).trim() : null,
          vehicleNo: vehicleNo ? String(vehicleNo).trim() : null,
          driverName: driverName ? String(driverName).trim() : null,
          remarks: remarks ? String(remarks).trim() : null,
          totalCartons,
          totalBoxes,
          discountPct: cleanDiscPct,
          discountAmt: cleanDiscAmt,
          packingCharge: cleanPacking,
          lorryCharge: cleanLorry,
          estimateSubtotal: cleanEstSubtotal,
          estimateTotal: cleanEstTotal,
          createdBy: req.user?.username || 'unknown',
          items: { create: resolvedItems }
        }
      });

      const challanNo = `DC-${String(inserted.id).padStart(4, '0')}`;
      const estimateNo = cleanDestType === 'TRANSPORTER'
        ? `EST-${String(inserted.id).padStart(4, '0')}`
        : null;
      const dispatch = await tx.factoryDispatch.update({
        where: { id: inserted.id },
        data: { challanNo, estimateNo },
        include: { items: true }
      });

      if (linkedOrder && cleanDestType === 'TRANSPORTER') {
        const dispatchByProdId = new Map();
        const dispatchByName = new Map();
        for (const ri of resolvedItems) {
          dispatchByProdId.set(ri.productId, (dispatchByProdId.get(ri.productId) || 0) + ri.cartons);
          dispatchByName.set(String(ri.productName).trim().toLowerCase(), (dispatchByName.get(String(ri.productName).trim().toLowerCase()) || 0) + ri.cartons);
        }
        let allFulfilled = true;
        for (const oi of linkedOrder.items) {
          const oiProd = oi.productId ? await tx.product.findUnique({ where: { id: oi.productId }, select: { factoryAliasId: true, name: true } }) : null;
          const addQty =
            (oi.productId ? (dispatchByProdId.get(oi.productId) || 0) : 0) ||
            (oiProd?.factoryAliasId ? (dispatchByProdId.get(oiProd.factoryAliasId) || 0) : 0) ||
            (dispatchByName.get(String(oi.product || '').trim().toLowerCase()) || 0);
          const nextDispatched = Number(oi.dispatchedQty || 0) + addQty;
          if (addQty > 0) {
            await tx.salesOrderItem.update({
              where: { id: oi.id },
              data: { dispatchedQty: nextDispatched }
            });
          }
          if (nextDispatched < Number(oi.qty || 0)) {
            allFulfilled = false;
          }
        }
        await tx.salesOrder.update({
          where: { id: linkedOrder.id },
          data: { status: allFulfilled ? 'DISPATCHED' : 'APPROVED' }
        });
      }

      const destLabel = cleanDestType === 'GODOWN'
        ? `Godown: ${destGodown.name}`
        : `Consignee: ${resolvedCustomerName} via ${resolvedTransporterName}${lrNumber ? ` (LR: ${lrNumber})` : ''}`;

      await writeAuditLog(tx, req, {
        module: 'dispatch',
        action: 'CREATE',
        recordId: dispatch.id,
        targetDate: isoDate,
        summary: `${challanNo}: Dispatched ${totalCartons} cartons (${totalBoxes} boxes) from ${fromGodown.name} -> ${destLabel}`,
        afterData: {
          challanNo,
          destinationType: cleanDestType,
          fromGodown: fromGodown.name,
          consignee: resolvedCustomerName,
          destination: destLabel,
          vehicleNo: dispatch.vehicleNo,
          driverName: dispatch.driverName,
          totalCartons,
          totalBoxes,
          items: resolvedItems.map((i) => ({ product: i.productName, cartons: i.cartons }))
        }
      });

      return dispatch;
    });

    if (isSupervisorUser(req)) {
      return res.json({
        ...created,
        estimateNo: null,
        discountPct: null,
        discountAmt: null,
        packingCharge: null,
        lorryCharge: null,
        estimateSubtotal: null,
        estimateTotal: null,
        items: (created.items || []).map((it) => ({ ...it, rate: null, amount: null }))
      });
    }
    res.json(created);
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

app.delete('/api/factory-dispatches/:id', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'dispatch', 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const dispatchId = parseInt(req.params.id, 10);
    if (!Number.isFinite(dispatchId)) return res.status(400).json({ error: 'Invalid dispatch ID.' });

    const reversed = await prisma.$transaction(async (tx) => {
      const dispatch = await tx.factoryDispatch.findUnique({
        where: { id: dispatchId },
        include: { items: true }
      });
      if (!dispatch) throw new Error('Dispatch record not found.');

      for (const item of dispatch.items) {
        if (dispatch.destinationType === 'GODOWN' && dispatch.toGodownId) {
          await adjustStockLedgerCartons(tx, {
            godownId: dispatch.toGodownId,
            productId: item.productId,
            productName: item.productName,
            deltaCartons: -item.cartons
          });
        }
        await adjustStockLedgerCartons(tx, {
          godownId: dispatch.fromGodownId,
          productId: item.productId,
          productName: item.productName,
          deltaCartons: item.cartons
        });
      }

      if (dispatch.salesOrderId && dispatch.destinationType === 'TRANSPORTER') {
        const order = await tx.salesOrder.findUnique({
          where: { id: dispatch.salesOrderId },
          include: { items: true }
        });
        if (order) {
          const dispProdIds = [...new Set(dispatch.items.map((i) => i.productId).filter(Boolean))];
          const ordProdIds = [...new Set(order.items.map((oi) => oi.productId).filter(Boolean))];
          const allProdRows = [...dispProdIds, ...ordProdIds].length > 0
            ? await tx.product.findMany({
                where: { id: { in: [...new Set([...dispProdIds, ...ordProdIds])] } },
                select: { id: true, factoryAliasId: true }
              })
            : [];
          const aliasMap = new Map(allProdRows.map((p) => [p.id, p.factoryAliasId]));

          for (const item of dispatch.items) {
            const itemNameLower = String(item.productName || '').trim().toLowerCase();
            const match = order.items.find((oi) =>
              oi.productId === item.productId ||
              (oi.productId && aliasMap.get(oi.productId) === item.productId) ||
              (item.productId && aliasMap.get(item.productId) === oi.productId) ||
              String(oi.product || '').trim().toLowerCase() === itemNameLower
            );
            if (match) {
              await tx.salesOrderItem.update({
                where: { id: match.id },
                data: { dispatchedQty: Math.max(0, Number(match.dispatchedQty || 0) - item.cartons) }
              });
            }
          }
          if (order.status === 'DISPATCHED') {
            await tx.salesOrder.update({
              where: { id: order.id },
              data: { status: 'APPROVED' }
            });
          }
        }
      }

      await tx.factoryDispatch.delete({ where: { id: dispatch.id } });

      await writeAuditLog(tx, req, {
        module: 'dispatch',
        action: 'DELETE',
        recordId: dispatch.id,
        targetDate: toIsoDateOnly(dispatch.date),
        summary: `Reversed ${dispatch.challanNo} (${dispatch.totalCartons} cartons restored to ${dispatch.fromGodownName})`,
        beforeData: {
          challanNo: dispatch.challanNo,
          destinationType: dispatch.destinationType,
          fromGodown: dispatch.fromGodownName,
          toGodown: dispatch.toGodownName,
          consignee: dispatch.customerName,
          transporter: dispatch.transporterName,
          totalCartons: dispatch.totalCartons
        },
        afterData: null
      });

      return { reversedId: dispatch.id, challanNo: dispatch.challanNo };
    });

    res.json(reversed);
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

// Unmatched API requests return JSON 404 rather than SPA HTML
app.use('/api', (req, res) => {
  res.status(404).json({ error: 'API endpoint not found.' });
});

// Serve Flutter Web SPA for all non-API GET/HEAD routes
if (hasWebBundle) {
  const missingAssetExt = /\.(js|mjs|css|wasm|json|map|png|jpg|jpeg|gif|svg|ico|webp|ttf|otf|woff|woff2)$/i;
  app.use((req, res, next) => {
    if (req.method !== 'GET' && req.method !== 'HEAD') {
      return next();
    }
    if (missingAssetExt.test(req.path)) {
      return res.status(404).end();
    }
    res.setHeader('Cache-Control', 'no-cache, no-store, must-revalidate');
    return res.sendFile(indexHtmlPath);
  });
}

// ==========================================
// THREE-ENTITY ITC & DUMMY TRANSIT (DM / RG)
// ==========================================

app.get('/api/dummy-movements', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'billing', 'view');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    const rows = await itcConsolidation.listDummyMovements(prisma, {
      month: req.query.month,
      companyProfileId: req.query.companyProfileId,
      includeDeleted: req.query.includeDeleted !== 'false',
    });
    res.json(rows);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/dummy-movements', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'billing', 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    const created = await itcConsolidation.createDummyMovement(prisma, req.body || {});
    res.status(201).json(created);
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

app.post('/api/dummy-movements/:id/cancel-soft-delete', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'billing', 'edit');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    const updated = await itcConsolidation.cancelAndSoftDeleteDummyMovement(prisma, req.params.id);
    res.json(updated);
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

app.get('/api/itc-consolidation/preview', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'billing', 'view');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    const data = await itcConsolidation.computeItcPool(prisma, req.query.month);
    res.json(data);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/itc-consolidation/generate', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'billing', 'add');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    const result = await itcConsolidation.generateItcConsolidation(prisma, req.body || {});
    res.status(201).json(result);
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

app.get('/api/itc-consolidation/reconciliation', async (req, res) => {
  try {
    const allowed = await canAccessModule(req, 'billing', 'view');
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });
    const data = await itcConsolidation.getItcReconciliation(prisma, req.query.month);
    res.json(data);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/gst-return/export', async (req, res) => {
  try {
    if (isSupervisorUser(req)) {
      return res.status(403).json({ error: 'Access denied.' });
    }
    const allowed =
      (await canAccessModule(req, 'reports', 'view')) ||
      (await canAccessModule(req, 'billing', 'view'));
    if (!allowed) return res.status(403).json({ error: 'Access denied.' });

    const now = new Date();
    const rawMonth = String(req.query.month || '').trim();
    const mMatch = /^(\d{4})-(\d{2})$/.exec(rawMonth);
    const year = mMatch ? parseInt(mMatch[1], 10) : now.getUTCFullYear();
    const monthIdx = mMatch ? parseInt(mMatch[2], 10) - 1 : now.getUTCMonth();
    const start = new Date(Date.UTC(year, monthIdx, 1, 0, 0, 0));
    const end = new Date(Date.UTC(year, monthIdx + 1, 1, 0, 0, 0));
    const monthLabel = `${year}-${String(monthIdx + 1).padStart(2, '0')}`;
    const compId = req.query.companyProfileId ? parseInt(req.query.companyProfileId, 10) : null;

    const compWhere = compId ? { companyProfileId: compId } : {};
    const [invoices, purchases, company] = await Promise.all([
      prisma.invoice.findMany({
        where: { ...compWhere, date: { gte: start, lt: end } },
        include: { companyProfile: { select: { name: true, gstin: true } } },
        orderBy: [{ date: 'asc' }, { number: 'asc' }],
      }),
      prisma.purchase.findMany({
        where: { ...compWhere, status: 'Active', date: { gte: start, lt: end } },
        orderBy: [{ date: 'asc' }, { number: 'asc' }],
      }),
      compId ? prisma.companyProfile.findUnique({ where: { id: compId } }) : Promise.resolve(null),
    ]);

    const csvEsc = (v) => `"${String(v ?? '').replace(/"/g, '""')}"`;
    const lines = [
      `GSTR-1 & ITC Monthly Summary (${monthLabel}) - ${company ? `${company.name} (${company.gstin})` : 'All Companies'}`,
      'Note: DM (Dummy) transit records are excluded from GSTR-1.',
      '',
      'OUTWARD SUPPLIES (RG + TRANS)',
      'Company,GSTIN,Series,Invoice No,Date,Customer,Taxable,CGST,SGST,IGST,Total GST,Grand Total,Settlement Mode,Month-End Consolidation,E-Way Bill',
    ];

    let outwardTaxable = 0;
    let outwardGst = 0;
    for (const inv of invoices) {
      const sub = Number(inv.subtotal || 0);
      const gst = Number(inv.tax || 0);
      outwardTaxable += sub;
      outwardGst += gst;
      const dStr = inv.date ? new Date(inv.date).toISOString().slice(0, 10) : '';
      lines.push([
        csvEsc(inv.companyProfile?.name || ''),
        csvEsc(inv.companyProfile?.gstin || ''),
        csvEsc(inv.series || ''),
        csvEsc(inv.number),
        csvEsc(dStr),
        csvEsc(inv.customer || ''),
        sub.toFixed(2),
        Number(inv.cgst || 0).toFixed(2),
        Number(inv.sgst || 0).toFixed(2),
        Number(inv.igst || 0).toFixed(2),
        gst.toFixed(2),
        Number(inv.grand_total || 0).toFixed(2),
        csvEsc(inv.settlementMode || 'FULL'),
        inv.isMonthEndConsolidation ? 'YES' : 'NO',
        csvEsc(inv.ewayBillNo || ''),
      ].join(','));
    }

    lines.push('');
    lines.push('INPUT PURCHASES (ITC)');
    lines.push('Purchase No,Supplier Bill No,Date,Supplier,Supplier Address,ITC Pool Tag,Taxable,CGST,SGST,IGST,Total GST,Total');
    let inputTaxable = 0;
    let inputGst = 0;
    for (const pur of purchases) {
      const sub = Number(pur.subtotal || 0);
      const gst = Number(pur.tax || 0);
      inputTaxable += sub;
      inputGst += gst;
      const dStr = pur.date ? new Date(pur.date).toISOString().slice(0, 10) : '';
      lines.push([
        csvEsc(pur.number),
        csvEsc(pur.billNo),
        csvEsc(dStr),
        csvEsc(pur.supplier),
        csvEsc(pur.supplierAddress || ''),
        csvEsc(pur.itcPoolTag || ''),
        sub.toFixed(2),
        Number(pur.cgst || 0).toFixed(2),
        Number(pur.sgst || 0).toFixed(2),
        Number(pur.igst || 0).toFixed(2),
        gst.toFixed(2),
        Number(pur.value || 0).toFixed(2),
      ].join(','));
    }

    res.json({
      month: monthLabel,
      companyName: company ? company.name : 'All Companies',
      outwardCount: invoices.length,
      purchaseCount: purchases.length,
      outwardTaxable: Number(outwardTaxable.toFixed(2)),
      outwardGst: Number(outwardGst.toFixed(2)),
      inputTaxable: Number(inputTaxable.toFixed(2)),
      inputGst: Number(inputGst.toFixed(2)),
      csvContent: lines.join('\n'),
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

const PORT = process.env.PORT || 5001;
const server = app.listen(PORT, () => {
  console.log(`Server running on port ${PORT}`);
});

// Graceful shutdown handling for container redeployments
const handleShutdown = async (signal) => {
  console.log(`Received ${signal}. Shutting down gracefully...`);
  server.close(async () => {
    console.log('HTTP server closed.');
    try {
      await prisma.$disconnect();
      console.log('Prisma database client disconnected cleanly.');
      process.exit(0);
    } catch (err) {
      console.error('Error during database disconnect:', err);
      process.exit(1);
    }
  });

  // Force exit if connections do not close within 10s
  setTimeout(() => {
    console.error('Forcefully terminating server after timeout.');
    process.exit(1);
  }, 10000).unref();
};

process.on('SIGTERM', () => handleShutdown('SIGTERM'));
process.on('SIGINT', () => handleShutdown('SIGINT'));
