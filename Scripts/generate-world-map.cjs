// Generates App/Resources/WorldMap.bin, the land outlines of the probe map, from the globalping.io website's
// rankings map (app/assets/images/rankings/world.json), which its bin/generate-rankings-map.js builds from
// Natural Earth 1:50m admin-0 countries (public domain, naturalearthdata.com).
//
// Usage: node Scripts/generate-world-map.cjs <globalping.io repo> [output file]
//
// The source holds one SVG path per country in a Mercator projection (833 units wide for 360°, from 169.36°W and
// 83.6°N). The paths are turned back into longitudes and latitudes, simplified and written as binary, little-endian:
//
//   UInt32 ring count, then for every ring: UInt32 point count, then its points as Int16 pairs of longitude and
//   latitude in hundredths of a degree. Longitudes are not wrapped at 180°: they run eastwards from -169.36°, the
//   map's west edge, to 190.64°, the same meridian one turn on, so no ring crosses the edge of the map.

const fs = require('fs');
const path = require('path');

const [ websiteRepo, output = path.resolve(__dirname, '../App/Resources/WorldMap.bin') ] = process.argv.slice(2);

if (!websiteRepo) {
	console.error('Usage: node Scripts/generate-world-map.cjs <globalping.io repo> [output file]');
	process.exit(1);
}

// The projection of the source, from bin/generate-rankings-map.js.
const WIDTH = 833;
const SCALE = WIDTH / (2 * Math.PI);
const LON_WEST = -169.36;
const LAT_TOP = 83.6;
const TOP_Y = Math.log(Math.tan(Math.PI / 4 + LAT_TOP * Math.PI / 360));

// In degrees and square degrees.
const TOLERANCE = 0.06;
const MIN_AREA = 0.03;

const unproject = ([ x, y ]) => [
	LON_WEST + x / WIDTH * 360,
	(2 * Math.atan(Math.exp(TOP_Y - y / SCALE)) - Math.PI / 2) * 180 / Math.PI,
];

// Paths are `M x y l dx dy … z`, one subpath per ring.
const parseRings = d => [ ...d.matchAll(/M([^z]*)z/g) ].map(([ , subpath ]) => {
	let numbers = subpath.match(/-?\d*\.?\d+/g).map(Number);
	let point = [ numbers[0], numbers[1] ];
	let ring = [ point ];

	for (let index = 2; index < numbers.length; index += 2) {
		point = [ point[0] + numbers[index], point[1] + numbers[index + 1] ];
		ring.push(point);
	}

	return ring.map(unproject);
});

const area = ring => Math.abs(ring.reduce((sum, [ x1, y1 ], index) => {
	let [ x2, y2 ] = ring[(index + 1) % ring.length];
	return sum + x1 * y2 - x2 * y1;
}, 0) / 2);

const segmentDistance = ([ x, y ], [ x1, y1 ], [ x2, y2 ]) => {
	let dx = x2 - x1;
	let dy = y2 - y1;
	let lengthSquared = dx * dx + dy * dy;
	let t = lengthSquared ? Math.max(0, Math.min(1, ((x - x1) * dx + (y - y1) * dy) / lengthSquared)) : 0;

	return Math.hypot(x - (x1 + t * dx), y - (y1 + t * dy));
};

// Douglas–Peucker on an open line.
const simplifyLine = (points, tolerance) => {
	let keep = new Uint8Array(points.length);
	let stack = [ [ 0, points.length - 1 ] ];
	keep[0] = keep[points.length - 1] = 1;

	while (stack.length) {
		let [ first, last ] = stack.pop();
		let farthest = -1;
		let distance = tolerance;

		for (let index = first + 1; index < last; index++) {
			let current = segmentDistance(points[index], points[first], points[last]);

			if (current > distance) {
				distance = current;
				farthest = index;
			}
		}

		if (farthest !== -1) {
			keep[farthest] = 1;
			stack.push([ first, farthest ], [ farthest, last ]);
		}
	}

	return points.filter((_, index) => keep[index]);
};

// A closed ring is simplified as two lines between its first point and the point farthest from it.
const simplifyRing = (ring, tolerance) => {
	let far = ring.reduce((best, point, index) => Math.hypot(point[0] - ring[0][0], point[1] - ring[0][1]) > Math.hypot(ring[best][0] - ring[0][0], ring[best][1] - ring[0][1]) ? index : best, 0);

	if (far === 0) {
		return ring;
	}

	return [
		...simplifyLine(ring.slice(0, far + 1), tolerance).slice(0, -1),
		...simplifyLine([ ...ring.slice(far), ring[0] ], tolerance).slice(0, -1),
	];
};

const countries = JSON.parse(fs.readFileSync(path.join(websiteRepo, 'app/assets/images/rankings/world.json'), 'utf8'));
const rings = countries
	.flatMap(country => parseRings(country.d))
	.filter(ring => area(ring) >= MIN_AREA)
	.map(ring => simplifyRing(ring, TOLERANCE))
	.filter(ring => ring.length >= 3);

const pointCount = rings.reduce((sum, ring) => sum + ring.length, 0);
const buffer = Buffer.alloc(4 + rings.length * 4 + pointCount * 4);
let offset = buffer.writeUInt32LE(rings.length, 0);

for (let ring of rings) {
	offset = buffer.writeUInt32LE(ring.length, offset);

	for (let [ lon, lat ] of ring) {
		offset = buffer.writeInt16LE(Math.round(lon * 100), offset);
		offset = buffer.writeInt16LE(Math.round(lat * 100), offset);
	}
}

fs.writeFileSync(output, buffer);
console.log(`${rings.length} rings, ${pointCount} points, ${buffer.length} bytes → ${output}`);
