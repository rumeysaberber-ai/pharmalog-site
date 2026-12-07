import test, { before, beforeEach, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import net from 'node:net';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
let runtime, db, server, baseUrl, token, owner, serverLog = '';
const date = '2026-12-07T12:00:00.000Z';
const product = (overrides = {}) => ({
    id: 'line-1', productId: 'product-1', productName: 'Test Ürünü',
    quantity: 1, price: 100, ...overrides
});
const sale = (overrides = {}) => ({
    externalSaleId: 'Botanik-Elden-1', externalCustomerId: 'customer-1',
    customerName: 'Test Danışan', phone: '05551112233', saleDate: date,
    products: [product()], ...overrides
});
const request = async (route, body, auth = token) => {
    const response = await fetch(`${baseUrl}${route}`, {
        method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${auth}` },
        body: JSON.stringify(body)
    });
    const data = await response.json();
    return { status: response.status, ...data };
};
const importSales = (sales, options = {}) => request('/api/integrations/pharmacy-sales/import', {
    sourceName: 'Botanik', sales, ...options
});
const range = {
    syncMode: 'replaceRange', syncRangeStart: '2026-12-07T00:00:00.000Z',
    syncRangeEnd: '2026-12-07T23:59:59.999Z'
};
const getPatient = () => db.Patient.findOne({ where: { UserId: owner.id } });
const patientData = async () => (await getPatient()).patient_data;

before(async () => {
    runtime = await fs.mkdtemp(path.join(os.tmpdir(), 'pharmalog-import-test-'));
    process.env.DERMASOFT_DB_PATH = path.join(runtime, 'test.sqlite');
    db = await import('../src/database.js');
    await db.sequelize.sync({ force: true });
    owner = await db.User.create({ username: 'import-test', password: 'test-only', role: 'admin', group: 'test-group' });
    await fs.copyFile(process.env.TEST_SERVER_PATH || path.join(root, 'server.js'), path.join(runtime, 'server.js'));
    await fs.writeFile(path.join(runtime, 'package.json'), '{"type":"module"}');
    await fs.cp(path.join(root, 'src'), path.join(runtime, 'src'), { recursive: true });
    await fs.symlink(path.join(root, 'node_modules'), path.join(runtime, 'node_modules'), 'dir');
    const listener = net.createServer();
    await new Promise(resolve => listener.listen(0, '127.0.0.1', resolve));
    const port = listener.address().port;
    await new Promise(resolve => listener.close(resolve));
    baseUrl = `http://127.0.0.1:${port}`;
    server = spawn(process.execPath, [path.join(runtime, 'server.js')], {
        cwd: runtime, env: { ...process.env, PORT: String(port), HOST: '127.0.0.1' },
        stdio: ['ignore', 'pipe', 'pipe']
    });
    server.stdout.on('data', chunk => { serverLog += chunk; });
    server.stderr.on('data', chunk => { serverLog += chunk; });
    for (let attempt = 0; attempt < 100; attempt++) {
        try {
            const result = await request('/api/login', { username: 'import-test', password: 'test-only' }, '');
            if (result.token) { token = result.token; return; }
        } catch {}
        await new Promise(resolve => setTimeout(resolve, 50));
    }
    throw new Error(`Server did not start: ${serverLog}`);
});
beforeEach(async () => { await db.Patient.destroy({ where: {} }); });
after(async () => {
    if (server && server.exitCode === null) {
        const exited = new Promise(resolve => server.once('exit', resolve));
        server.kill('SIGTERM');
        await exited;
    }
    if (db) await db.sequelize.close();
    if (runtime) await fs.rm(runtime, { recursive: true, force: true });
});

test('first import creates one patient with one visit', async () => {
    const result = await importSales([sale()]);
    assert.equal(result.status, 200);
    assert.equal(result.created, 1);
    assert.equal(await db.Patient.count(), 1);
    assert.equal((await patientData()).visits.length, 1);
});

test('same day and products with changed receipt/line IDs are skipped', async () => {
    await importSales([sale()]);
    const before = await patientData();
    const result = await importSales([sale({ externalSaleId: 'Botanik-Elden-999', products: [product({ id: 'line-999' })] })]);
    assert.equal(result.skipped, 1);
    assert.equal(result.updated, 0);
    assert.equal(result.refreshed, 0);
    assert.deepEqual(await patientData(), before);
});

test('identical receipt is a no-op without changing timestamps or visit ID', async () => {
    await importSales([sale()]);
    const before = (await getPatient()).toJSON();
    const result = await importSales([sale()]);
    assert.equal(result.skipped, 1);
    assert.equal(result.refreshed, 0);
    assert.deepEqual((await getPatient()).toJSON(), before);
});

test('replaceRange retains skipped original visit when receipt ID changes', async () => {
    await importSales([sale()], range);
    const before = await patientData();
    const result = await importSales([sale({ externalSaleId: 'renumbered' })], range);
    assert.equal(result.skipped, 1);
    assert.equal(result.removed, 0);
    assert.deepEqual(await patientData(), before);
});

test('product ordering and numeric string values do not create duplicates', async () => {
    const second = product({ id: 'line-2', productId: 'product-2', productName: 'İkinci Ürün' });
    await importSales([sale({ products: [product(), second] })]);
    const result = await importSales([sale({ externalSaleId: 'new-id', products: [second, product({ quantity: '1', price: '100' })] })]);
    assert.equal(result.skipped, 1);
    assert.equal((await patientData()).visits.length, 1);
});

test('split lines with equal total product quantity are skipped', async () => {
    await importSales([sale({ products: [product({ quantity: 2 })] })]);
    const result = await importSales([sale({ externalSaleId: 'split-receipt', products: [product(), product({ id: 'split-line' })] })]);
    assert.equal(result.skipped, 1);
    assert.equal((await patientData()).visits.length, 1);
});

test('multiple receipts merged into one daily visit remain idempotent after renumbering', async () => {
    const sales = [sale(), sale({ externalSaleId: 'receipt-2', products: [product({ id: 'line-2', productId: 'product-2' })] })];
    await importSales(sales);
    const before = await patientData();
    const result = await importSales(sales.map((item, i) => ({ ...item, externalSaleId: `renumbered-${i}` })));
    assert.equal(result.skipped, 1);
    assert.deepEqual(await patientData(), before);
});

test('same products on a different day create a new visit', async () => {
    await importSales([sale()]);
    const result = await importSales([sale({ externalSaleId: 'next-day', saleDate: '2026-12-08T12:00:00.000Z' })]);
    assert.equal(result.updated, 1);
    assert.equal((await patientData()).visits.length, 2);
});

test('same Turkish calendar day is detected across the UTC midnight boundary', async () => {
    await importSales([sale({ saleDate: '2026-12-06T21:30:00.000Z' })]);
    const result = await importSales([sale({ externalSaleId: 'evening', saleDate: '2026-12-07T20:30:00.000Z' })]);
    assert.equal(result.skipped, 1);
    assert.equal((await patientData()).visits.length, 1);
});

test('different Turkish calendar days are distinct even within the same UTC day', async () => {
    await importSales([sale({ saleDate: '2026-12-07T20:30:00.000Z' })]);
    const result = await importSales([sale({ externalSaleId: 'after-midnight', saleDate: '2026-12-07T21:30:00.000Z' })]);
    assert.equal(result.updated, 1);
    assert.equal((await patientData()).visits.length, 2);
});

test('different products on the same day are not incorrectly skipped', async () => {
    await importSales([sale()]);
    const result = await importSales([sale({ externalSaleId: 'different-product', products: [product({ productId: 'other-product' })] })]);
    assert.equal(result.skipped, 0);
    assert.equal(result.updated, 1);
});

test('quantity correction refreshes the same receipt without a second visit', async () => {
    await importSales([sale()]);
    const id = (await patientData()).visits[0].id;
    const result = await importSales([sale({ products: [product({ quantity: 3 })] })]);
    const visits = (await patientData()).visits;
    assert.equal(result.refreshed, 1);
    assert.equal(visits.length, 1);
    assert.equal(visits[0].id, id);
    assert.equal(visits[0].products[0].quantity, 3);
});

test('price correction refreshes existing receipt', async () => {
    await importSales([sale()]);
    const result = await importSales([sale({ products: [product({ price: 150 })] })]);
    assert.equal(result.refreshed, 1);
    assert.equal((await patientData()).visits[0].products[0].price, 150);
});

test('another patient buying the same products is imported normally', async () => {
    await importSales([sale()]);
    const result = await importSales([sale({ customerName: 'Başka Danışan', phone: '05559998877', externalCustomerId: 'customer-2' })]);
    assert.equal(result.created, 1);
    assert.equal(await db.Patient.count(), 2);
});

test('another automation source does not overwrite Botanik even if receipt IDs collide', async () => {
    await importSales([sale()]);
    const result = await importSales([sale()], { sourceName: 'OtherPharmacy' });
    assert.equal(result.updated, 1);
    const visits = (await patientData()).visits;
    assert.equal(visits.length, 2);
    assert.deepEqual(visits.map(v => v.integrationMeta.sourceName).sort(), ['Botanik', 'OtherPharmacy']);
});

test('manual visit is preserved even if its metadata contains the same externalSaleId', async () => {
    await db.Patient.create({ id: 'manual-patient', fullName: 'Test Danışan', phone: '05551112233', UserId: owner.id,
        patient_data: { visits: [{ id: 'manual-visit', date, products: [product()],
            integrationMeta: { sourceType: 'manual', sourceName: 'Botanik', externalSaleId: 'Botanik-Elden-1' } }] } });
    const result = await importSales([sale()]);
    assert.equal(result.updated, 1);
    const visits = (await patientData()).visits;
    assert.equal(visits.length, 2);
    assert.ok(visits.some(v => v.id === 'manual-visit'));
});

test('preview agrees with import: repeated content is skipped and original is not removed', async () => {
    await importSales([sale()]);
    const result = await request('/api/integrations/pharmacy-sales/preview', {
        sourceName: 'Botanik', startDate: '2026-12-07', endDate: '2026-12-07',
        sales: [sale({ externalSaleId: 'renumbered' })]
    });
    assert.equal(result.status, 200);
    assert.equal(result.summary.skippedSales, 1);
    assert.equal(result.summary.removedSales, 0);
    assert.equal(result.summary.refreshedSales, 0);
});

test('concurrent scheduled/manual requests create exactly one patient and visit', async () => {
    const results = await Promise.all(Array.from({ length: 6 }, () => importSales([sale()])));
    assert.ok(results.every(result => result.status === 200));
    assert.equal(results.reduce((sum, result) => sum + result.created, 0), 1);
    assert.equal(results.reduce((sum, result) => sum + result.skipped, 0), 5);
    assert.equal(await db.Patient.count(), 1);
    assert.equal((await patientData()).visits.length, 1);
});

test('empty rejected request releases the import queue', async () => {
    assert.equal((await importSales([])).status, 400);
    assert.equal((await importSales([sale()])).created, 1);
});

test('replaceRange still removes a deleted sale while retaining unchanged ones', async () => {
    const other = sale({ customerName: 'Silinen Satış', phone: '05559990000', externalCustomerId: 'deleted', externalSaleId: 'deleted' });
    await importSales([sale(), other], range);
    const result = await importSales([sale({ externalSaleId: 'renumbered' })], range);
    assert.equal(result.skipped, 1);
    assert.equal(result.removed, 1);
    assert.equal((await patientData()).visits.length, 1);
    const removedPatient = await db.Patient.findOne({ where: { fullName: 'Silinen Satış' } });
    assert.equal(removedPatient.patient_data.visits.length, 0);
});
