// Zero-dependency standard QR Code encoder (ISO/IEC 18004) producing an exact
// boolean matrix and an optimized single-path SVG string with 4-module quiet zone.
// Core Reed-Solomon / BCH / mask tables adapted from davidshimjs/qrcodejs (MIT).

const MODE_8BIT_BYTE = 4;
const ECL = { L: 1, M: 0, Q: 3, H: 2 };

const EXP_TABLE = new Array(256);
const LOG_TABLE = new Array(256);
for (let i = 0; i < 8; i++) EXP_TABLE[i] = 1 << i;
for (let i = 8; i < 256; i++) {
  EXP_TABLE[i] = EXP_TABLE[i - 4] ^ EXP_TABLE[i - 5] ^ EXP_TABLE[i - 6] ^ EXP_TABLE[i - 8];
}
for (let i = 0; i < 255; i++) LOG_TABLE[EXP_TABLE[i]] = i;

function glog(n) {
  if (n < 1) throw new Error(`glog(${n})`);
  return LOG_TABLE[n];
}
function gexp(n) {
  while (n < 0) n += 255;
  while (n >= 256) n -= 255;
  return EXP_TABLE[n];
}

class Polynomial {
  constructor(num, shift) {
    let offset = 0;
    while (offset < num.length && num[offset] === 0) offset++;
    this.num = new Array(num.length - offset + shift);
    for (let i = 0; i < num.length - offset; i++) this.num[i] = num[i + offset];
  }
  get(i) { return this.num[i]; }
  getLength() { return this.num.length; }
  multiply(e) {
    const num = new Array(this.getLength() + e.getLength() - 1).fill(0);
    for (let i = 0; i < this.getLength(); i++) {
      for (let j = 0; j < e.getLength(); j++) {
        num[i + j] ^= gexp(glog(this.get(i)) + glog(e.get(j)));
      }
    }
    return new Polynomial(num, 0);
  }
  mod(e) {
    if (this.getLength() - e.getLength() < 0) return this;
    const ratio = glog(this.get(0)) - glog(e.get(0));
    const num = this.num.slice();
    for (let i = 0; i < e.getLength(); i++) num[i] ^= gexp(glog(e.get(i)) + ratio);
    return new Polynomial(num, 0).mod(e);
  }
}

class BitBuffer {
  constructor() { this.buffer = []; this.length = 0; }
  put(num, len) {
    for (let i = 0; i < len; i++) this.putBit(((num >>> (len - i - 1)) & 1) === 1);
  }
  putBit(bit) {
    const idx = Math.floor(this.length / 8);
    if (this.buffer.length <= idx) this.buffer.push(0);
    if (bit) this.buffer[idx] |= 0x80 >>> (this.length % 8);
    this.length++;
  }
}

const PATTERN_POS = [
  [], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34],
  [6, 22, 38], [6, 24, 42], [6, 26, 46], [6, 28, 50], [6, 30, 54], [6, 32, 58], [6, 34, 62],
  [6, 26, 46, 66], [6, 26, 48, 70], [6, 26, 50, 74], [6, 30, 54, 78], [6, 30, 56, 82], [6, 30, 58, 86], [6, 34, 62, 90],
  [6, 28, 50, 72, 94], [6, 26, 50, 74, 98], [6, 30, 54, 78, 102], [6, 28, 54, 80, 106], [6, 32, 58, 84, 110], [6, 30, 58, 86, 114], [6, 34, 62, 90, 118],
  [6, 26, 50, 74, 98, 122], [6, 30, 54, 78, 102, 126], [6, 26, 52, 78, 104, 130], [6, 30, 56, 82, 108, 134], [6, 34, 60, 86, 112, 138], [6, 30, 58, 86, 114, 142], [6, 34, 62, 90, 118, 146],
  [6, 30, 54, 78, 102, 126, 150], [6, 24, 50, 76, 102, 128, 154], [6, 28, 54, 80, 106, 132, 158], [6, 32, 58, 84, 110, 136, 162], [6, 26, 54, 82, 110, 138, 166], [6, 30, 58, 86, 114, 142, 170],
];

const RS_BLOCKS = [
  [1,26,19],[1,26,16],[1,26,13],[1,26,9],[1,44,34],[1,44,28],[1,44,22],[1,44,16],
  [1,70,55],[1,70,44],[2,35,17],[2,35,13],[1,100,80],[2,50,32],[2,50,24],[4,25,9],
  [1,134,108],[2,67,43],[2,33,15,2,34,16],[2,33,11,2,34,12],[2,86,68],[4,43,27],[4,43,19],[4,43,15],
  [2,98,78],[4,49,31],[2,32,14,4,33,15],[4,39,13,1,40,14],[2,121,97],[2,60,38,2,61,39],[4,40,18,2,41,19],[4,40,14,2,41,15],
  [2,146,116],[3,58,36,2,59,37],[4,36,16,4,37,17],[4,36,12,4,37,13],[2,86,68,2,87,69],[4,69,43,1,70,44],[6,43,19,2,44,20],[6,43,15,2,44,16],
  [4,101,81],[1,80,50,4,81,51],[4,50,22,4,51,23],[3,36,12,8,37,13],[2,116,92,2,117,93],[6,58,36,2,59,37],[4,46,20,6,47,21],[7,42,14,4,43,15],
  [4,133,107],[8,59,37,1,60,38],[8,44,20,4,45,21],[12,33,11,4,34,12],[3,145,115,1,146,116],[4,64,40,5,65,41],[11,36,16,5,37,17],[11,36,12,5,37,13],
  [5,109,87,1,110,88],[5,65,41,5,66,42],[5,54,24,7,55,25],[11,36,12,7,37,13],[5,122,98,1,123,99],[7,73,45,3,74,46],[15,43,19,2,44,20],[3,45,15,13,46,16],
  [1,135,107,5,136,108],[10,74,46,1,75,47],[1,50,22,15,51,23],[2,42,14,17,43,15],[5,150,120,1,151,121],[9,69,43,4,70,44],[17,50,22,1,51,23],[2,42,14,19,43,15],
  [3,141,113,4,142,114],[3,70,44,11,71,45],[17,47,21,4,48,22],[9,39,13,16,40,14],[3,135,107,5,136,108],[3,67,41,13,68,42],[15,54,24,5,55,25],[15,43,15,10,44,16],
  [4,144,116,4,145,117],[17,68,42],[17,50,22,6,51,23],[19,46,16,6,47,17],[2,139,111,7,140,112],[17,74,46],[7,54,24,16,55,25],[34,37,13],
  [4,151,121,5,152,122],[4,75,47,14,76,48],[11,54,24,14,55,25],[16,45,15,14,46,16],[6,147,117,4,148,118],[6,73,45,14,74,46],[11,54,24,16,55,25],[30,46,16,2,47,17],
  [8,132,106,4,133,107],[8,75,47,13,76,48],[7,54,24,22,55,25],[22,45,15,13,46,16],[10,142,114,2,143,115],[19,74,46,4,75,47],[28,50,22,6,51,23],[33,46,16,4,47,17],
  [8,152,122,4,153,123],[22,73,45,3,74,46],[8,53,23,26,54,24],[12,45,15,28,46,16],[3,147,117,10,148,118],[3,73,45,23,74,46],[4,54,24,31,55,25],[11,45,15,31,46,16],
  [7,146,116,7,147,117],[21,73,45,7,74,46],[1,53,23,37,54,24],[19,45,15,26,46,16],[5,145,115,10,146,116],[19,75,47,10,76,48],[15,54,24,25,55,25],[23,45,15,25,46,16],
  [13,145,115,3,146,116],[2,74,46,29,75,47],[42,54,24,1,55,25],[23,45,15,28,46,16],[17,145,115],[10,74,46,23,75,47],[10,54,24,35,55,25],[19,45,15,35,46,16],
  [17,145,115,1,146,116],[14,74,46,21,75,47],[29,54,24,19,55,25],[11,45,15,46,46,16],[13,145,115,6,146,116],[14,74,46,23,75,47],[44,54,24,7,55,25],[59,46,16,1,47,17],
  [12,151,121,7,152,122],[12,75,47,26,76,48],[39,54,24,14,55,25],[22,45,15,41,46,16],[6,151,121,14,152,122],[6,75,47,34,76,48],[46,54,24,10,55,25],[2,45,15,64,46,16],
  [17,152,122,4,153,123],[29,74,46,14,75,47],[49,54,24,10,55,25],[24,45,15,46,46,16],[4,152,122,18,153,123],[13,74,46,32,75,47],[48,54,24,14,55,25],[42,45,15,32,46,16],
  [20,147,117,4,148,118],[40,75,47,7,76,48],[43,54,24,22,55,25],[10,45,15,67,46,16],[19,148,118,6,149,119],[18,75,47,31,76,48],[34,54,24,34,55,25],[20,45,15,61,46,16],
];

const CAPACITY = [
  [17,14,11,7],[32,26,20,14],[53,42,32,24],[78,62,46,34],[106,84,60,44],[134,106,74,58],[154,122,86,64],[192,152,108,84],
  [230,180,130,98],[271,213,151,119],[321,251,177,137],[367,287,203,155],[425,331,241,177],[458,362,258,194],[520,412,292,220],[586,450,322,250],
  [644,504,364,280],[718,560,394,310],[792,624,442,338],[858,666,482,382],[929,711,509,403],[1003,779,565,439],[1091,857,611,461],[1171,911,661,511],
  [1273,997,715,535],[1367,1059,751,593],[1465,1125,805,625],[1528,1190,868,658],[1628,1264,908,698],[1732,1370,982,742],[1840,1452,1030,790],[1952,1538,1112,842],
  [2068,1628,1168,898],[2188,1722,1228,958],[2303,1809,1283,983],[2431,1911,1351,1051],[2563,1989,1423,1093],[2699,2099,1499,1139],[2809,2213,1579,1219],[2953,2331,1663,1273],
];

const G15 = 1335;
const G18 = 7973;
const G15_MASK = 21522;

function bchDigit(data) {
  let d = 0;
  while (data !== 0) { d++; data >>>= 1; }
  return d;
}
function bchTypeInfo(data) {
  let d = data << 10;
  while (bchDigit(d) - bchDigit(G15) >= 0) d ^= G15 << (bchDigit(d) - bchDigit(G15));
  return ((data << 10) | d) ^ G15_MASK;
}
function bchTypeNumber(data) {
  let d = data << 12;
  while (bchDigit(d) - bchDigit(G18) >= 0) d ^= G18 << (bchDigit(d) - bchDigit(G18));
  return (data << 12) | d;
}
function getMask(maskPattern, i, j) {
  switch (maskPattern) {
    case 0: return (i + j) % 2 === 0;
    case 1: return i % 2 === 0;
    case 2: return j % 3 === 0;
    case 3: return (i + j) % 3 === 0;
    case 4: return (Math.floor(i / 2) + Math.floor(j / 3)) % 2 === 0;
    case 5: return ((i * j) % 2) + ((i * j) % 3) === 0;
    case 6: return (((i * j) % 2) + ((i * j) % 3)) % 2 === 0;
    case 7: return (((i * j) % 3) + ((i + j) % 2)) % 2 === 0;
    default: throw new Error(`bad maskPattern:${maskPattern}`);
  }
}
function errorCorrectPoly(len) {
  let a = new Polynomial([1], 0);
  for (let i = 0; i < len; i++) a = a.multiply(new Polynomial([1, gexp(i)], 0));
  return a;
}
function getRsBlocks(typeNumber, ecl) {
  const offset = ecl === ECL.L ? 0 : ecl === ECL.M ? 1 : ecl === ECL.Q ? 2 : 3;
  const row = RS_BLOCKS[(typeNumber - 1) * 4 + offset];
  const list = [];
  for (let i = 0; i < row.length; i += 3) {
    const count = row[i], totalCount = row[i + 1], dataCount = row[i + 2];
    for (let j = 0; j < count; j++) list.push({ totalCount, dataCount });
  }
  return list;
}
function utf8Bytes(text) {
  if (typeof TextEncoder !== 'undefined') return Array.from(new TextEncoder().encode(text));
  const out = [];
  for (let i = 0; i < text.length; i++) {
    const c = text.charCodeAt(i);
    if (c < 0x80) out.push(c);
    else if (c < 0x800) out.push(0xc0 | (c >> 6), 0x80 | (c & 0x3f));
    else if (c < 0xd800 || c >= 0xe000) out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
    else {
      i++;
      const cp = 0x10000 + (((c & 0x3ff) << 10) | (text.charCodeAt(i) & 0x3ff));
      out.push(0xf0 | (cp >> 18), 0x80 | ((cp >> 12) & 0x3f), 0x80 | ((cp >> 6) & 0x3f), 0x80 | (cp & 0x3f));
    }
  }
  return out;
}

function getLostPoint(modules, n) {
  let lost = 0;
  for (let r = 0; r < n; r++) {
    for (let c = 0; c < n; c++) {
      let same = 0;
      const dark = modules[r][c];
      for (let dr = -1; dr <= 1; dr++) {
        if (r + dr < 0 || r + dr >= n) continue;
        for (let dc = -1; dc <= 1; dc++) {
          if (c + dc < 0 || c + dc >= n || (dr === 0 && dc === 0)) continue;
          if (dark === modules[r + dr][c + dc]) same++;
        }
      }
      if (same > 5) lost += 3 + same - 5;
    }
  }
  for (let r = 0; r < n - 1; r++) {
    for (let c = 0; c < n - 1; c++) {
      const cnt = (modules[r][c] ? 1 : 0) + (modules[r + 1][c] ? 1 : 0) + (modules[r][c + 1] ? 1 : 0) + (modules[r + 1][c + 1] ? 1 : 0);
      if (cnt === 0 || cnt === 4) lost += 3;
    }
  }
  for (let r = 0; r < n; r++) {
    for (let c = 0; c < n - 6; c++) {
      if (modules[r][c] && !modules[r][c + 1] && modules[r][c + 2] && modules[r][c + 3] && modules[r][c + 4] && !modules[r][c + 5] && modules[r][c + 6]) lost += 40;
    }
  }
  for (let c = 0; c < n; c++) {
    for (let r = 0; r < n - 6; r++) {
      if (modules[r][c] && !modules[r + 1][c] && modules[r + 2][c] && modules[r + 3][c] && modules[r + 4][c] && !modules[r + 5][c] && modules[r + 6][c]) lost += 40;
    }
  }
  let darkCount = 0;
  for (let r = 0; r < n; r++) for (let c = 0; c < n; c++) if (modules[r][c]) darkCount++;
  lost += (Math.abs((100 * darkCount) / (n * n) - 50) / 5) * 10;
  return lost;
}

function buildData(typeNumber, ecl, bytes) {
  const rsBlocks = getRsBlocks(typeNumber, ecl);
  const buf = new BitBuffer();
  buf.put(MODE_8BIT_BYTE, 4);
  buf.put(bytes.length, typeNumber < 10 ? 8 : 16);
  for (let i = 0; i < bytes.length; i++) buf.put(bytes[i], 8);

  let totalDataCount = 0;
  for (const b of rsBlocks) totalDataCount += b.dataCount;
  if (buf.length > totalDataCount * 8) throw new Error('QR payload overflow');
  if (buf.length + 4 <= totalDataCount * 8) buf.put(0, 4);
  while (buf.length % 8 !== 0) buf.putBit(false);
  while (buf.length < totalDataCount * 8) {
    buf.put(0xec, 8);
    if (buf.length >= totalDataCount * 8) break;
    buf.put(0x11, 8);
  }

  let offset = 0;
  let maxDc = 0;
  let maxEc = 0;
  const dcdata = [];
  const ecdata = [];
  for (const b of rsBlocks) {
    const dcCount = b.dataCount;
    const ecCount = b.totalCount - dcCount;
    maxDc = Math.max(maxDc, dcCount);
    maxEc = Math.max(maxEc, ecCount);
    const dc = new Array(dcCount);
    for (let i = 0; i < dcCount; i++) dc[i] = 0xff & buf.buffer[i + offset];
    offset += dcCount;
    const rsPoly = errorCorrectPoly(ecCount);
    const modPoly = new Polynomial(dc, rsPoly.getLength() - 1).mod(rsPoly);
    const ec = new Array(rsPoly.getLength() - 1);
    for (let i = 0; i < ec.length; i++) {
      const modIdx = i + modPoly.getLength() - ec.length;
      ec[i] = modIdx >= 0 ? modPoly.get(modIdx) : 0;
    }
    dcdata.push(dc);
    ecdata.push(ec);
  }

  const out = [];
  for (let i = 0; i < maxDc; i++) for (let r = 0; r < rsBlocks.length; r++) if (i < dcdata[r].length) out.push(dcdata[r][i]);
  for (let i = 0; i < maxEc; i++) for (let r = 0; r < rsBlocks.length; r++) if (i < ecdata[r].length) out.push(ecdata[r][i]);
  return out;
}

function makeMatrix(typeNumber, ecl, data, test, maskPattern) {
  const n = typeNumber * 4 + 17;
  const m = Array.from({ length: n }, () => new Array(n).fill(null));
  const probe = (row, col) => {
    for (let r = -1; r <= 7; r++) {
      if (row + r < 0 || row + r >= n) continue;
      for (let c = -1; c <= 7; c++) {
        if (col + c < 0 || col + c >= n) continue;
        m[row + r][col + c] =
          (r >= 0 && r <= 6 && (c === 0 || c === 6)) ||
          (c >= 0 && c <= 6 && (r === 0 || r === 6)) ||
          (r >= 2 && r <= 4 && c >= 2 && c <= 4);
      }
    }
  };
  probe(0, 0);
  probe(n - 7, 0);
  probe(0, n - 7);

  const pos = PATTERN_POS[typeNumber - 1];
  for (let i = 0; i < pos.length; i++) {
    for (let j = 0; j < pos.length; j++) {
      const row = pos[i], col = pos[j];
      if (m[row][col] !== null) continue;
      for (let r = -2; r <= 2; r++) {
        for (let c = -2; c <= 2; c++) {
          m[row + r][col + c] = r === -2 || r === 2 || c === -2 || c === 2 || (r === 0 && c === 0);
        }
      }
    }
  }
  for (let r = 8; r < n - 8; r++) if (m[r][6] === null) m[r][6] = r % 2 === 0;
  for (let c = 8; c < n - 8; c++) if (m[6][c] === null) m[6][c] = c % 2 === 0;

  const typeInfoBits = bchTypeInfo((ecl << 3) | maskPattern);
  for (let i = 0; i < 15; i++) {
    const mod = !test && ((typeInfoBits >> i) & 1) === 1;
    if (i < 6) m[i][8] = mod;
    else if (i < 8) m[i + 1][8] = mod;
    else m[n - 15 + i][8] = mod;

    if (i < 8) m[8][n - i - 1] = mod;
    else if (i < 9) m[8][15 - i] = mod;
    else m[8][15 - i - 1] = mod;
  }
  m[n - 8][8] = !test;

  if (typeNumber >= 7) {
    const bits = bchTypeNumber(typeNumber);
    for (let i = 0; i < 18; i++) {
      const mod = !test && ((bits >> i) & 1) === 1;
      m[Math.floor(i / 3)][(i % 3) + n - 11] = mod;
      m[(i % 3) + n - 11][Math.floor(i / 3)] = mod;
    }
  }

  let inc = -1, row = n - 1, bitIdx = 7, byteIdx = 0;
  for (let col = n - 1; col > 0; col -= 2) {
    if (col === 6) col--;
    for (;;) {
      for (let c = 0; c < 2; c++) {
        if (m[row][col - c] === null) {
          let dark = false;
          if (byteIdx < data.length) dark = ((data[byteIdx] >>> bitIdx) & 1) === 1;
          if (getMask(maskPattern, row, col - c)) dark = !dark;
          m[row][col - c] = dark;
          bitIdx--;
          if (bitIdx === -1) { byteIdx++; bitIdx = 7; }
        }
      }
      row += inc;
      if (row < 0 || row >= n) { row -= inc; inc = -inc; break; }
    }
  }
  return m;
}

/**
 * Encode arbitrary UTF-8 text into a standard QR matrix + compact SVG path.
 * Automatically falls back from level M to level L for very long share URIs.
 */
export function encodeQrMatrix(text, preferredLevel = 'M') {
  const str = String(text || '');
  if (!str) throw new Error('Empty QR payload');
  const bytes = utf8Bytes(str);
  const levels = preferredLevel === 'M' ? ['M', 'L'] : [preferredLevel];
  let typeNumber = 0;
  let chosenLevel = 'M';
  for (const lv of levels) {
    const col = lv === 'L' ? 0 : lv === 'M' ? 1 : lv === 'Q' ? 2 : 3;
    for (let v = 1; v <= CAPACITY.length; v++) {
      if (bytes.length <= CAPACITY[v - 1][col]) {
        typeNumber = v;
        chosenLevel = lv;
        break;
      }
    }
    if (typeNumber) break;
  }
  if (!typeNumber) throw new Error('QR payload exceeds version 40 capacity');

  const ecl = ECL[chosenLevel];
  const data = buildData(typeNumber, ecl, bytes);
  let bestMask = 0;
  let minLost = Infinity;
  for (let mask = 0; mask < 8; mask++) {
    const testM = makeMatrix(typeNumber, ecl, data, true, mask);
    const lost = getLostPoint(testM, testM.length);
    if (lost < minLost) { minLost = lost; bestMask = mask; }
  }
  const modules = makeMatrix(typeNumber, ecl, data, false, bestMask);
  const size = modules.length;

  // Merge adjacent horizontal dark modules into compact SVG path segments.
  const parts = [];
  for (let r = 0; r < size; r++) {
    let c = 0;
    while (c < size) {
      if (!modules[r][c]) { c++; continue; }
      const start = c;
      while (c < size && modules[r][c]) c++;
      const run = c - start;
      parts.push(`M${start},${r}h${run}v1h-${run}z`);
    }
  }
  return {
    version: typeNumber,
    level: chosenLevel,
    size,
    modules,
    path: parts.join(''),
  };
}
