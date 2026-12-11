// Runs the globalping.io website's results-table helpers on fixtures and writes what they produce, so
// `HttpSizeTests` and `AddressLinesTests` can compare the app's port with the website:
// - the HTTP size column of `src/assets/js/utils/http-size.js`, with its mode picked over every target's results as
//   `src/views/pages/_index.html` does, written as `<case>.json`;
// - `splitIPv6` of `src/views/components/results-table-output.html` on the addresses below, written as `ipv6.json`.
//
// Usage: node Scripts/generate-http-size-expectations.cjs <path to globalping.io repo> <fixtures dir> <output dir>

const fs = require('fs');
const path = require('path');
const vm = require('vm');

const [ websiteRoot, fixturesDir, outputDir ] = process.argv.slice(2);

if (!websiteRoot || !fixturesDir || !outputDir) {
	console.error('Usage: node Scripts/generate-http-size-expectations.cjs <globalping.io repo> <fixtures dir> <output dir>');
	process.exit(1);
}

// Each case: the fixture of each target, relative to the fixtures dir, in target order.
const CASES = {
	'content-length': [ 'live/http.json' ],
	'content-length-partial': [ 'http-size/content-length-partial.json' ],
	'content-length-mixed-case': [ 'http-size/mixed-case.json' ],
	'content-length-arrays': [ 'breakdown/http-explicit.json' ],
	'differing-array': [ 'http-size/differing-array.json' ],
	'body': [ 'breakdown/http-inferred.json' ],
	'non-ascii': [ 'http-size/non-ascii.json' ],
	'truncated': [ 'http-size/truncated.json' ],
	'truncated-spec': [ 'spec/measurement-http.json' ],
	'no-body': [ 'http-size/head-no-body.json' ],
	'failed': [ 'live/http-failed.json' ],
	'two-targets': [ 'http-size/non-ascii.json', 'http-size/mixed-case.json' ],
};

const IPV6_ADDRESSES = [
	'2a00:1450:4001:82b::200e',
	'2001:db8:85a3:0:0:8a2e:370:7334',
	'2001:db8:1::2:3',
	'2001:db8::1:2:3',
	'1:2:3:4:5::',
	'2606:4700::6810:84e5',
	'2001:db8::1',
	'::ffff:192.0.2.1',
	'::',
	'fe80::1%en0',
	'192.0.2.1',
	'',
];

const src = file => path.join(websiteRoot, 'src', file);
const { getHttpSize, getHttpSizeLabel, getHttpSizeMode } = require(src('assets/js/utils/http-size.js'));

/** The source of a method, `name (…) { … }`, found by its name and closed by brace matching. */
function methodSource (html, name) {
	let start = html.indexOf(`${name} (`);

	if (start < 0) {
		throw new Error(`Method ${name} not found`);
	}

	let index = html.indexOf('{', html.indexOf(')', start));
	let depth = 0;

	for (; index < html.length; index++) {
		if (html[index] === '{') {
			depth++;
		} else if (html[index] === '}' && --depth === 0) {
			return html.slice(start, index + 1);
		}
	}

	throw new Error(`Method ${name} is not closed`);
}

const tableHtml = fs.readFileSync(src('views/components/results-table-output.html'), 'utf8');
const { splitIPv6 } = vm.runInNewContext(`({ ${methodSource(tableHtml, 'splitIPv6')} })`, { Boolean });

function run (files) {
	let measurements = files.map(file => JSON.parse(fs.readFileSync(path.join(fixturesDir, file), 'utf8')));
	// `_index.html`: `getHttpSizeMode(testResults.flat().map(res => res.result))`.
	let mode = getHttpSizeMode(measurements.flatMap(m => m.results.map(res => res.result)));
	let sizes = measurements.map(m => m.results.map((res) => {
		let size = getHttpSize(res.result, mode);

		return size.text === null ? null : size;
	}));

	return { mode, title: getHttpSizeLabel(mode), sizes };
}

fs.mkdirSync(outputDir, { recursive: true });

for (let [ name, files ] of Object.entries(CASES)) {
	fs.writeFileSync(path.join(outputDir, `${name}.json`), JSON.stringify(run(files), null, '\t') + '\n');
	console.log(name);
}

let lines = Object.fromEntries(IPV6_ADDRESSES.map(address => [ address, splitIPv6(address) ]));

fs.writeFileSync(path.join(outputDir, 'ipv6.json'), JSON.stringify(lines, null, '\t') + '\n');
console.log('ipv6');
