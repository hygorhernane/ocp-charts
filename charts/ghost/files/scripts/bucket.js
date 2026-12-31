// bucket.js put | get: copy the newest backup to the bucket and delete old ones there, or bring one back.
const { fs, say, fail, need } = require('/scripts/lib.js'), path = require('path'), { pipeline } = require('stream/promises');
const { S3Client, PutObjectCommand, GetObjectCommand, ListObjectsV2Command, DeleteObjectsCommand, CreateMultipartUploadCommand, UploadPartCommand, CompleteMultipartUploadCommand } = need('@aws-sdk/client-s3');
const e = process.env, Bucket = e.S3_BUCKET, prefix = e.S3_PREFIX.replace(/^\/+|\/+$/g, '') + '/', s3 = new S3Client({ region: e.S3_REGION, ...(e.S3_ENDPOINT && { endpoint: e.S3_ENDPOINT, forcePathStyle: true }), maxAttempts: 5 });
const names = (all) => [...new Set(all.map((k) => k.slice(prefix.length).split('/')[0]))].filter((n) => /^20.*Z$/.test(n)).sort();
async function list() { const all = []; let ContinuationToken; do { const r = await s3.send(new ListObjectsV2Command({ Bucket, Prefix: prefix, ContinuationToken })); all.push(...(r.Contents ?? []).map((o) => o.Key)); ContinuationToken = r.NextContinuationToken; } while (ContinuationToken); return all; }
const PART = 64 * 2 ** 20;
async function put(file, Key) {
  const size = fs.statSync(file).size; if (size <= PART) return s3.send(new PutObjectCommand({ Bucket, Key, Body: fs.readFileSync(file) }));
  const { UploadId } = await s3.send(new CreateMultipartUploadCommand({ Bucket, Key })), Parts = [], f = fs.openSync(file), b = Buffer.alloc(PART);
  for (let at = 0, PartNumber = 1; at < size; PartNumber++) { const n = fs.readSync(f, b, 0, PART, at); const r = await s3.send(new UploadPartCommand({ Bucket, Key, UploadId, PartNumber, Body: b.subarray(0, n) })); Parts.push({ PartNumber, ETag: r.ETag }); at += n; }
  await s3.send(new CompleteMultipartUploadCommand({ Bucket, Key, UploadId, MultipartUpload: { Parts } }));
}
const FILES = ['database.sql.gz', 'content.tar.gz', 'SHA256SUMS'];      // the list of checksums last: with it, the copy is complete
(async () => {
  if (process.argv[2] === 'put') {
    const n = fs.readdirSync('/backup').filter((x) => /^20.*Z$/.test(x)).sort().at(-1); for (const f of FILES) await put(`/backup/${n}/${f}`, `${prefix}${n}/${f}`); say(`backup ${n} is in the bucket ${Bucket}`);
    const all = await list(), old = names(all).slice(0, -Number(e.KEEP)); for (const o of old) { await s3.send(new DeleteObjectsCommand({ Bucket, Delete: { Objects: all.filter((k) => k.startsWith(`${prefix}${o}/`)).map((Key) => ({ Key })) } })); say(`older backup ${o} deleted in the bucket`); }
  } else {
    const all = await list(), there = names(all).filter((n) => all.includes(`${prefix}${n}/SHA256SUMS`)), n = e.RESTORE === 'latest' ? there.at(-1) : e.RESTORE;
    if (!there.includes(n)) { say(`no backup "${e.RESTORE}" in the bucket (there: ${there.join(' ') || 'none'}); looking on the volume`); return; }
    if (fs.existsSync(`/backup/${n}/SHA256SUMS`)) return say(`backup ${n} is on the volume`);
    fs.mkdirSync(`/backup/${n}`, { recursive: true }); for (const f of FILES) await pipeline((await s3.send(new GetObjectCommand({ Bucket, Key: `${prefix}${n}/${f}` }))).Body, fs.createWriteStream(path.join('/backup', n, f))); say(`backup ${n} came from the bucket`);
  }
})().catch((x) => fail(`bucket ${Bucket}: ${x.name} ${x.message}`));
