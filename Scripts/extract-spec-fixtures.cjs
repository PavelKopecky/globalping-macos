const fs = require('fs');
const path = require('path');
// Usage: node Scripts/extract-spec-fixtures.cjs <globalping repo> <output dir>
// Uses the js-yaml package from the globalping repo's node_modules.
const apiRepo = process.argv[2];
const yaml = require(path.join(apiRepo, 'node_modules/js-yaml'));
const src = path.join(apiRepo, 'public/v1/components');
const out = process.argv[3];
fs.mkdirSync(out, { recursive: true });
const examples = yaml.load(fs.readFileSync(path.join(src, 'examples.yaml'), 'utf8')).components.examples;
const map = {
  probes: 'probes.json',
  createMeasurementPingLocations: 'request-ping-locations.json',
  createMeasurementPingLocationsLimit: 'request-ping-locations-limit.json',
  createMeasurementPingLocationsMagic: 'request-ping-locations-magic.json',
  createMeasurementPingCustom: 'request-ping-custom.json',
  createMeasurementPingLocationsMeasurementId: 'request-ping-measurement-id.json',
  createMeasurementResponse: 'create-response.json',
  getPingMeasurementResponse: 'measurement-ping.json',
  getTracerouteMeasurementResponse: 'measurement-traceroute.json',
  getSimpleDnsMeasurementResponse: 'measurement-dns.json',
  getTraceDnsMeasurementResponse: 'measurement-dns-trace.json',
  getMtrMeasurementResponse: 'measurement-mtr.json',
  getHttpMeasurementResponse: 'measurement-http.json',
  nonAuthenticatedLimits: 'limits-anonymous.json',
  authenticatedLimits: 'limits-authenticated.json',
};
for (const [key, file] of Object.entries(map)) {
  fs.writeFileSync(path.join(out, file), JSON.stringify(examples[key].value, null, 2) + '\n');
}
const responses = yaml.load(fs.readFileSync(path.join(src, 'responses.yaml'), 'utf8')).components.responses;
const ex = (r, k) => responses[r].content['application/json'].examples[k].value;
fs.writeFileSync(path.join(out, 'error-400-validation.json'), JSON.stringify(ex('400', 'json'), null, 2) + '\n');
fs.writeFileSync(path.join(out, 'error-404.json'), JSON.stringify(ex('404', 'json'), null, 2) + '\n');
fs.writeFileSync(path.join(out, 'error-422-no-probes.json'), JSON.stringify(ex('measurements422', 'json'), null, 2) + '\n');
fs.writeFileSync(path.join(out, 'error-429-rate-limit.json'), JSON.stringify(ex('measurements429', 'rateLimitExceeded'), null, 2) + '\n');
fs.writeFileSync(path.join(out, 'error-429-credits.json'), JSON.stringify(ex('measurements429', 'insufficientCredits'), null, 2) + '\n');
fs.writeFileSync(path.join(out, 'error-429-get.json'), JSON.stringify(ex('measurement429', 'json'), null, 2) + '\n');
console.log('done', fs.readdirSync(out).length);
