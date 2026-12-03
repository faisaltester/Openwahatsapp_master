const fs = require('node:fs');
const Database = require('better-sqlite3');

const db = new Database('data/main.sqlite');
const targetId = '23c424df-34be-44f8-8ab1-9feac00e04af';
const rawKey = 'owa_k1_20f16cb8ca53c670dfe52557ae20493e7fadce2cf0efbb0edba5f90f1d190450';

const stmt = db.prepare('UPDATE api_keys SET isActive = 1 WHERE id = ?');
const res = stmt.run(targetId);
console.log('Restored isActive=1 for API key, affected rows:', res.changes);

fs.writeFileSync('data/.api-key', rawKey, 'utf-8');
console.log('Saved raw API key to data/.api-key successfully!');

const check = db.prepare('SELECT id, name, keyPrefix, role, isActive FROM api_keys WHERE id = ?').get(targetId);
console.log('Verified Database Row:', check);
