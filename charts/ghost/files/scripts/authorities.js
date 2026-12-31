// Join the certificate authorities of the ConfigMap in one file.
const fs = require('fs'), files = fs.readdirSync('/ca-own').filter((f) => /\.(crt|pem)$/.test(f));
const all = files.map((f) => fs.readFileSync(`/ca-own/${f}`, 'utf8').trim()).join('\n') + '\n';
if (!all.includes('BEGIN CERTIFICATE')) { console.error('chart: trustedCA.existingConfigMap has no certificate in a key that ends in .crt or .pem'); process.exit(1); }
fs.writeFileSync('/ca/all.pem', all); console.log(`chart: ${all.split('BEGIN CERTIFICATE').length - 1} certificate authorities of your own`);
