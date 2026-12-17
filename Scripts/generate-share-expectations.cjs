// Runs the globalping.io website's share functions (Copy Markdown and the CLI command of
// `src/views/components/results-share.html`, on results prepared by `src/views/pages/_index.html`) on measurement
// fixtures, and writes what they produce, so `MeasurementShareTests` can compare the app's port with the website.
//
// The website is set up as when it opens a shared link (`?measurement=<ids>`): measurements load one after another,
// the request parameters come from the API's responses, and results are sorted by location.
//
// The port fixes three website bugs, applied here in the same way:
// - `extraValues.errorStatus` (DNS and HTTP errors) is a string, so the website writes `undefined: `undefinedundefined``;
//   it is left out.
// - A DNS status with a code name has an empty title, so the website writes `: `NOERROR``; it is titled `Status`.
// - Markdown throws for a measurement without locations (the API's default, anywhere); its title then reads `from World`.
//
// The port also differs in comparisons of the same target name and in HTTP comparisons, which no fixture covers: the
// Markdown has a section for each target rather than one for each target name, titled for HTTP with the target's URL
// when both are on the same host, and the CLI command builds each HTTP target's URL from its own measurement's options
// rather than the second's.
//
// Usage: node Scripts/generate-share-expectations.cjs <path to globalping.io repo> <fixtures dir> <output dir>

const fs = require('fs');
const path = require('path');
const vm = require('vm');

const [ websiteRoot, fixturesDir, outputDir ] = process.argv.slice(2);

if (!websiteRoot || !fixturesDir || !outputDir) {
	console.error('Usage: node Scripts/generate-share-expectations.cjs <globalping.io repo> <fixtures dir> <output dir>');
	process.exit(1);
}

// Each case: the fixture of each target, relative to the fixtures dir, in target order.
const CASES = {
	'ping': [ 'live/ping.json' ],
	'ping-twelve': [ 'live/breakdown-ping.json' ],
	'ping-comparison': [ 'live/breakdown-ping.json', 'live/breakdown-ping-compare.json' ],
	'ping-offline': [ 'breakdown/ping-offline.json' ],
	'ping-tcp': [ 'share/ping-tcp.json' ],
	'ping-ipv6': [ 'share/ping-ipv6.json' ],
	'traceroute': [ 'live/traceroute.json' ],
	'traceroute-ip': [ 'share/traceroute-ip.json' ],
	'mtr': [ 'live/mtr.json' ],
	'mtr-udp': [ 'share/mtr-udp.json' ],
	'dns': [ 'live/dns.json' ],
	'dns-options': [ 'share/dns-options.json' ],
	'dns-timeout': [ 'share/dns-timeout.json' ],
	'dns-trace': [ 'live/dns-trace.json' ],
	'dns-trace-failed': [ 'share/dns-trace-aaaa.json' ],
	'http': [ 'live/http.json' ],
	'http-options': [ 'share/http-options.json' ],
	'http-404': [ 'share/http-404.json' ],
	'http-failed': [ 'live/http-failed.json' ],
};

const DEFAULT_LIMIT = 1;
const src = file => path.join(websiteRoot, 'src', file);
const _ = require(src('assets/js/_.js'));
const { getHttpSize } = require(src('assets/js/utils/http-size.js'));

const PROBE_NO_TIMING_VALUE = _.getProbeTimeOutValue();
const PROBE_STATUS_FAILED = _.getProbeStatusFailedValue();
const PROBE_STATUS_OFFLINE = _.getProbeStatusOfflineValue();
const PROBE_OFFLINE_TEXT = 'Probe offline';

/** The source of a component method, `name (…) { … }`, found by its two-tab indentation. */
function methodSource (html, name) {
	let start = html.indexOf(`\n\t\t${name} (`);

	if (start < 0) {
		throw new Error(`Method ${name} not found`);
	}

	let index = html.indexOf('{', html.indexOf(')', start));
	let depth = 0;

	for (; index < html.length; index++) {
		if (html[index] === '{') {
			depth++;
		} else if (html[index] === '}' && --depth === 0) {
			return html.slice(start + 3, index + 1);
		}
	}

	throw new Error(`Method ${name} is not closed`);
}

/** An object with the named methods of a component, evaluated with the given module-level values in scope. */
function methods (html, names, scope) {
	let body = `({\n${names.map(name => methodSource(html, name)).join(',\n')}\n})`;

	return vm.runInNewContext(body, { ...scope, Math, Number, Object, Array, Set, JSON, String, RegExp });
}

function state (values) {
	let data = { ...values };

	return {
		get: key => key.split('.').reduce((value, part) => value?.[part], data),
		set: (key, value) => { data[key] = value; },
	};
}

const indexHtml = fs.readFileSync(src('views/pages/_index.html'), 'utf8');
const shareHtml = fs.readFileSync(src('views/components/results-share.html'), 'utf8');

const index = methods(indexHtml, [
	'prepareRegularResults',
	'getResponseStats',
	'isDnsTraceEnabled',
	'getLastHop',
	'getLastHopRtts',
	'getLastHopTimingStats',
	'getLastHopLastTiming',
	'getFailureProbeRawOutput',
	'createQualityString',
	'calcQuality',
	'checkAreTimingsReady',
], { _, getHttpSize, PROBE_NO_TIMING_VALUE, PROBE_STATUS_FAILED, PROBE_STATUS_OFFLINE, PROBE_OFFLINE_TEXT });

// The table cells are not part of the shared output.
index.createEmptyTableCells = () => [];
index.createTableDataForTarget = () => ({});

const share = (() => {
	let script = shareHtml.slice(shareHtml.indexOf('<script>') + 8, shareHtml.lastIndexOf('</script>'));
	let component = {};
	let requireStub = (name) => {
		if (name.endsWith('/_')) {
			return _;
		}

		if (name.endsWith('/ip-regex')) {
			return require(src('assets/js/utils/ip-regex.js'));
		}

		return {};
	};

	vm.runInNewContext(script, { require: requireStub, component, Ractive: { isServer: true }, URLSearchParams });

	return component.exports;
})();

/** The website's `testReqParams` after loading the measurements of a shared link, one after another. */
function requestParams (measurements) {
	let params;

	measurements.forEach((measurement, resNumber) => {
		let testRes = JSON.parse(JSON.stringify(measurement));
		let ipVersion = testRes.measurementOptions?.ipVersion;

		// Every response's options lose their IP version, which is added back last.
		if (testRes.measurementOptions?.ipVersion) {
			delete testRes.measurementOptions.ipVersion;
		}

		delete testRes.results;
		delete testRes.status;
		delete testRes.updatedAt;
		delete testRes.createdAt;

		params = {
			inProgressUpdates: false,
			limit: DEFAULT_LIMIT,
			...testRes,
			...resNumber > 0 && { locations: params.locations },
			measurementOptions: {
				trace: false,
				...testRes.measurementOptions,
				...ipVersion && { ipVersion },
			},
		};
	});

	return params;
}

function run (name, files) {
	let measurements = files.map(file => JSON.parse(fs.readFileSync(path.join(fixturesDir, file), 'utf8')));
	let testReqParams = requestParams(measurements);
	let measurementsMetadata = Object.fromEntries(measurements.map((m, i) => [ i, { target: m.target, measurementId: m.id } ]));
	let measurementLink = `https://globalping.io/?measurement=${measurements.map(m => m.id).join(',')}`;

	let testResults = measurements.map(m => m.results.map((res, resIdx) => ({
		id: m.id,
		clientSideId: resIdx,
		target: m.target,
		type: m.type,
		status: m.status,
		...res,
	})));

	let indexState = state({ testReqParams });
	let prepared = index.prepareRegularResults.call(Object.assign(Object.create(index), indexState), testResults, 'none');

	prepared = _.sortGpMeasurementResults(prepared, 'location', 'asc', 0);

	for (let probe of prepared) {
		for (let stats of probe.statsPerTarget) {
			if (stats.extraValues) {
				delete stats.extraValues.errorStatus;

				if (stats.extraValues.dnsStatus?.text === '') {
					stats.extraValues.dnsStatus.text = 'Status';
				}
			}
		}
	}

	let shareState = state({
		testReqParams,
		measurementsMetadata,
		expectedTargetsCnt: measurements.length,
		isInfiniteModeRes: false,
		measurementLink,
		preparedTestResults: prepared,
		realTimeTestResResponse: measurements,
	});
	let context = Object.assign(Object.create(share), shareState);

	context.createCliCommand();

	let markdownParams = { ...testReqParams, locations: testReqParams.locations ?? [{ magic: 'World' }] };
	let markdownContext = Object.assign(Object.create(share), state({ ...Object.fromEntries([ 'measurementsMetadata', 'expectedTargetsCnt', 'isInfiniteModeRes', 'measurementLink', 'preparedTestResults', 'realTimeTestResResponse' ].map(key => [ key, shareState.get(key) ])), testReqParams: markdownParams }));

	markdownContext.createMarkdownResults();

	fs.writeFileSync(path.join(outputDir, `${name}.cli.txt`), shareState.get('cliCommand'));
	fs.writeFileSync(path.join(outputDir, `${name}.md`), markdownContext.get('markdownResults'));
}

fs.mkdirSync(outputDir, { recursive: true });

for (let [ name, files ] of Object.entries(CASES)) {
	run(name, files);
	console.log(name);
}
