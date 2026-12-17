/* HB1 in the browser: Base32, deterministic CBOR, the card model, canonical
   URIs, vCard 3.0, the link allow-list and Ed25519 verification. A port of
   HatbandCore; spec/vectors keeps the two decoders honest. No DOM here. */

// MARK: - Errors

/** Every failure carries a `code` to switch on; the message is for logs. */
export class HBError extends Error {
  constructor(code, message, detail) {
    super(message || code);
    this.name = new.target.name;
    this.code = code;
    if (detail) Object.assign(this, detail);
  }
}
export class Base32Error extends HBError {}
export class Base64Error extends HBError {}
export class CBORError extends HBError {}
export class HB1Error extends HBError {}
export class CardError extends HBError {}

// MARK: - Bytes

const utf8 = new TextEncoder();
const utf8Strict = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true });

export function utf8Encode(text) {
  return utf8.encode(text);
}

export function utf8Length(text) {
  return utf8.encode(text).length;
}

export function hexEncode(bytes, upper = false) {
  let out = '';
  for (const b of bytes) out += (b < 16 ? '0' : '') + b.toString(16);
  return upper ? out.toUpperCase() : out;
}

export function hexDecode(text) {
  if (text.length % 2 !== 0 || /[^0-9a-fA-F]/.test(text)) throw new TypeError('not hex');
  const out = new Uint8Array(text.length / 2);
  for (let i = 0; i < out.length; i++) out[i] = parseInt(text.slice(i * 2, i * 2 + 2), 16);
  return out;
}

export function bytesEqual(a, b) {
  return a.length === b.length && compareBytes(a, b) === 0;
}

/** Lexicographic, shorter prefix first: the order deterministic CBOR keys use. */
export function compareBytes(a, b) {
  const n = Math.min(a.length, b.length);
  for (let i = 0; i < n; i++) if (a[i] !== b[i]) return a[i] - b[i];
  return a.length - b.length;
}

export function concatBytes(...parts) {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let offset = 0;
  for (const p of parts) {
    out.set(p, offset);
    offset += p.length;
  }
  return out;
}

// MARK: - Base32 (RFC 4648, unpadded, the QR alphanumeric subset)

const BASE32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

export function base32Encode(bytes) {
  let out = '';
  let buffer = 0;
  let bits = 0;
  for (const byte of bytes) {
    buffer = (buffer << 8) | byte;
    bits += 8;
    while (bits >= 5) {
      bits -= 5;
      out += BASE32[(buffer >> bits) & 31];
    }
    buffer &= (1 << bits) - 1;
  }
  if (bits > 0) out += BASE32[(buffer << (5 - bits)) & 31];
  return out;
}

/** Either case, any run of trailing `=`. Rejects other characters,
    impossible lengths and non-zero fill bits, so every accepted spelling
    re-encodes to itself once upper-cased and stripped. */
export function base32Decode(text) {
  let end = text.length;
  while (end > 0 && text.charCodeAt(end - 1) === 0x3d) end--;
  const values = new Array(end);
  for (let i = 0; i < end; i++) {
    const c = text.charCodeAt(i);
    if (c >= 0x41 && c <= 0x5a) values[i] = c - 0x41;
    else if (c >= 0x61 && c <= 0x7a) values[i] = c - 0x61;
    else if (c >= 0x32 && c <= 0x37) values[i] = c - 0x32 + 26;
    else throw new Base32Error('invalidCharacter');
  }
  switch (end % 8) {
    case 1: case 3: case 6: throw new Base32Error('invalidLength');
    default: break;
  }
  const out = new Uint8Array(Math.floor(end * 5 / 8));
  let n = 0;
  let buffer = 0;
  let bits = 0;
  for (const value of values) {
    buffer = (buffer << 5) | value;
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      out[n++] = (buffer >> bits) & 0xff;
      buffer &= (1 << bits) - 1;
    }
  }
  if (buffer !== 0) throw new Base32Error('nonZeroPadding');
  return out;
}

// MARK: - Base64 (standard padded, or URL-safe unpadded)

const BASE64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
const BASE64URL = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';

export function base64Encode(bytes, url = false) {
  const alphabet = url ? BASE64URL : BASE64;
  let out = '';
  let buffer = 0;
  let bits = 0;
  for (const byte of bytes) {
    buffer = (buffer << 8) | byte;
    bits += 8;
    while (bits >= 6) {
      bits -= 6;
      out += alphabet[(buffer >> bits) & 63];
    }
    buffer &= (1 << bits) - 1;
  }
  if (bits > 0) out += alphabet[(buffer << (6 - bits)) & 63];
  if (!url) while (out.length % 4 !== 0) out += '=';
  return out;
}

export function base64Decode(text, url = false) {
  let end = text.length;
  let padding = 0;
  while (end > 0 && text.charCodeAt(end - 1) === 0x3d) {
    end--;
    padding++;
  }
  if (padding > 0 && (padding > 2 || (end + padding) % 4 !== 0)) throw new Base64Error('invalidPadding');
  const values = new Array(end);
  for (let i = 0; i < end; i++) {
    const c = text.charCodeAt(i);
    if (c >= 0x41 && c <= 0x5a) values[i] = c - 0x41;
    else if (c >= 0x61 && c <= 0x7a) values[i] = c - 0x61 + 26;
    else if (c >= 0x30 && c <= 0x39) values[i] = c - 0x30 + 52;
    else if (c === (url ? 0x2d : 0x2b)) values[i] = 62;
    else if (c === (url ? 0x5f : 0x2f)) values[i] = 63;
    else throw new Base64Error('invalidCharacter');
  }
  if (end % 4 === 1) throw new Base64Error('invalidLength');
  const out = new Uint8Array(Math.floor(end * 6 / 8));
  let n = 0;
  let buffer = 0;
  let bits = 0;
  for (const value of values) {
    buffer = (buffer << 6) | value;
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      out[n++] = (buffer >> bits) & 0xff;
      buffer &= (1 << bits) - 1;
    }
  }
  if (buffer !== 0) throw new Base64Error('nonZeroPadding');
  return out;
}

// MARK: - CBOR (RFC 8949 §4.2.1, decode rejects anything else)

/* Values: integers are numbers when safe and BigInt beyond 2^53; bytes are
   Uint8Array; text, arrays, booleans and null are themselves; maps are Map.
   Map keys are checked strictly increasing on the wire, which also rules
   out duplicates. */

export const CBOR_MAX_DEPTH = 32;
const MAX_SAFE = BigInt(Number.MAX_SAFE_INTEGER);

export function cborDecode(input) {
  const bytes = input instanceof Uint8Array ? input : Uint8Array.from(input);
  let offset = 0;
  const fail = (code, detail) => { throw new CBORError(code, code, detail); };
  const byte = () => {
    if (offset >= bytes.length) fail('truncated');
    return bytes[offset++];
  };
  const bigEndian = (n) => {
    if (bytes.length - offset < n) fail('truncated');
    let v = 0n;
    for (let i = 0; i < n; i++) v = (v << 8n) | BigInt(bytes[offset++]);
    return v;
  };
  const argument = (major, info) => {
    if (info < 24) return info;
    switch (info) {
      case 24: { const v = byte(); if (v < 24) fail('notShortestForm'); return v; }
      case 25: { const v = Number(bigEndian(2)); if (v <= 0xff) fail('notShortestForm'); return v; }
      case 26: { const v = Number(bigEndian(4)); if (v <= 0xffff) fail('notShortestForm'); return v; }
      case 27: {
        const v = bigEndian(8);
        if (v <= 0xffffffffn) fail('notShortestForm');
        return v <= MAX_SAFE ? Number(v) : v;
      }
      case 31: return fail('indefiniteLength');
      default: return fail('unsupported', { major, info });
    }
  };
  // A length bounded by what remains, so a hostile head cannot allocate.
  const length = (major, info) => {
    const v = argument(major, info);
    if (typeof v === 'bigint' || v > bytes.length - offset) fail('truncated');
    return v;
  };
  const item = (depth) => {
    const initial = byte();
    const major = initial >> 5;
    const info = initial & 0x1f;
    switch (major) {
      case 0:
        return argument(major, info);
      case 1: {
        const v = argument(major, info);
        return typeof v === 'bigint' || v >= Number.MAX_SAFE_INTEGER ? -1n - BigInt(v) : -1 - v;
      }
      case 2: {
        const n = length(major, info);
        const out = bytes.slice(offset, offset + n);
        offset += n;
        return out;
      }
      case 3: {
        const n = length(major, info);
        let text;
        try { text = utf8Strict.decode(bytes.subarray(offset, offset + n)); } catch { fail('invalidUTF8'); }
        offset += n;
        return text;
      }
      case 4: {
        if (depth >= CBOR_MAX_DEPTH) fail('tooDeep');
        const n = length(major, info);
        const out = new Array(n);
        for (let i = 0; i < n; i++) out[i] = item(depth + 1);
        return out;
      }
      case 5: {
        if (depth >= CBOR_MAX_DEPTH) fail('tooDeep');
        const n = length(major, info);
        if (n > (bytes.length - offset) / 2) fail('truncated');
        const map = new Map();
        let previous = null;
        for (let i = 0; i < n; i++) {
          const start = offset;
          const key = item(depth + 1);
          const keyBytes = bytes.subarray(start, offset);
          if (previous !== null && compareBytes(previous, keyBytes) >= 0) fail('mapKeysNotOrdered');
          previous = keyBytes;
          map.set(key, item(depth + 1));
        }
        return map;
      }
      case 7:
        switch (info) {
          case 20: return false;
          case 21: return true;
          case 22: return null;
          default: return fail('unsupported', { major, info });
        }
      default:
        return fail('unsupported', { major, info });
    }
  };
  const value = item(0);
  if (offset !== bytes.length) fail('trailingBytes');
  return value;
}

export function cborEncode(value) {
  const out = [];
  encodeInto(value, out);
  return Uint8Array.from(out);
}

function header(major, value, out) {
  const v = BigInt(value);
  const m = major << 5;
  if (v < 0n) throw new RangeError('negative argument');
  if (v < 24n) out.push(m | Number(v));
  else if (v <= 0xffn) out.push(m | 24, Number(v));
  else if (v <= 0xffffn) { out.push(m | 25); bigEndianInto(v, 2, out); }
  else if (v <= 0xffffffffn) { out.push(m | 26); bigEndianInto(v, 4, out); }
  else if (v <= 0xffffffffffffffffn) { out.push(m | 27); bigEndianInto(v, 8, out); }
  else throw new RangeError('integer exceeds 64 bits');
}

function bigEndianInto(v, n, out) {
  for (let shift = BigInt((n - 1) * 8); shift >= 0n; shift -= 8n) out.push(Number((v >> shift) & 0xffn));
}

function encodeInto(value, out) {
  if (typeof value === 'number') {
    if (!Number.isSafeInteger(value)) throw new TypeError('not an integer');
    return value >= 0 ? header(0, value, out) : header(1, -1 - value, out);
  }
  if (typeof value === 'bigint') return value >= 0n ? header(0, value, out) : header(1, -1n - value, out);
  if (typeof value === 'string') {
    const b = utf8.encode(value);
    header(3, b.length, out);
    for (const x of b) out.push(x);
    return undefined;
  }
  if (value instanceof Uint8Array) {
    header(2, value.length, out);
    for (const x of value) out.push(x);
    return undefined;
  }
  if (Array.isArray(value)) {
    header(4, value.length, out);
    for (const x of value) encodeInto(x, out);
    return undefined;
  }
  if (value instanceof Map) {
    const entries = [...value].map(([k, v]) => [cborEncode(k), v]).sort((a, b) => compareBytes(a[0], b[0]));
    header(5, entries.length, out);
    for (const [k, v] of entries) {
      for (const x of k) out.push(x);
      encodeInto(v, out);
    }
    return undefined;
  }
  if (typeof value === 'boolean') return out.push(value ? 0xf5 : 0xf4);
  if (value === null) return out.push(0xf6);
  throw new TypeError('not a CBOR value');
}

/** The JSON shape of spec/vectors: maps become objects keyed by the decimal
    key, bytes become {hex}. For tests and debugging, never for the wire. */
export function cborToJSON(value) {
  if (value instanceof Map) {
    const out = {};
    for (const [k, v] of value) out[String(k)] = cborToJSON(v);
    return out;
  }
  if (value instanceof Uint8Array) return { hex: hexEncode(value) };
  if (Array.isArray(value)) return value.map(cborToJSON);
  if (typeof value === 'bigint') return value.toString();
  return value;
}

// MARK: - HB1 wire forms

export const HB1_HOST = 'hatband.link';
export const HB1_URL_PREFIX = 'https://hatband.link/#';
export const HB1_FORMAT_TAG = '1';
/** The characters outside the Base32 alphabet, so a fragment is self-describing. */
const HB1_POSSIBLE_TAGS = new Set(['0', '1', '8', '9']);
export const HB1_FILE_MAGIC = Uint8Array.of(0x48, 0x42, 0x31, 0x00);
/** Hard ceiling on any form, in CBOR bytes. */
export const HB1_MAX_BYTES = 32768;
/** Base32 characters that ceiling can need; a longer fragment is refused
    before anything is allocated for it. */
export const HB1_MAX_FRAGMENT = Math.ceil(HB1_MAX_BYTES * 8 / 5);

const WHITESPACE_EDGES = /^\p{White_Space}+|\p{White_Space}+$/gu;

/** The CBOR behind a URL (any case in scheme and host), a bare fragment,
    or a fragment with its leading `#`. */
export function hb1Fragment(text) {
  let s = String(text).replace(WHITESPACE_EDGES, '');
  if (s.startsWith('#')) {
    s = s.slice(1);
  } else {
    const hash = s.indexOf('#');
    if (hash >= 0) {
      if (s.slice(0, hash).toLowerCase() !== HB1_URL_PREFIX.slice(0, -1)) throw new HB1Error('notHatband');
      s = s.slice(hash + 1);
    }
  }
  const tag = s.slice(0, 1);
  if (!HB1_POSSIBLE_TAGS.has(tag)) throw new HB1Error('notHatband');
  if (tag !== HB1_FORMAT_TAG) throw new HB1Error('unsupportedFormat', 'unsupported format', { tag });
  let end = s.length;
  while (end > 1 && s.charCodeAt(end - 1) === 0x3d) end--;
  if (end - 1 > HB1_MAX_FRAGMENT) throw new HB1Error('tooLarge', 'too large', { characters: end - 1 });
  try {
    return base32Decode(s.slice(1));
  } catch {
    throw new HB1Error('notHatband');
  }
}

export function hb1DecodeURL(text) {
  return hb1DecodeCBOR(hb1Fragment(text));
}

export function hb1DecodeFile(input) {
  const bytes = input instanceof Uint8Array ? input : Uint8Array.from(input);
  if (bytes.length < HB1_FILE_MAGIC.length || !bytesEqual(bytes.subarray(0, 4), HB1_FILE_MAGIC)) {
    throw new HB1Error('badMagic');
  }
  return hb1DecodeCBOR(bytes.subarray(4));
}

/** The card map. Shape checks happen in `cardFromMap`. */
export function hb1DecodeCBOR(bytes) {
  if (bytes.length > HB1_MAX_BYTES) throw new HB1Error('tooLarge', 'too large', { size: bytes.length });
  const value = cborDecode(bytes);
  if (!(value instanceof Map)) throw new CardError('notAMap');
  return value;
}

export function hb1URL(map) {
  return HB1_URL_PREFIX + HB1_FORMAT_TAG + base32Encode(cborEncode(map));
}

// MARK: - Card

export const FieldKey = Object.freeze({
  flags: 0, name: 1, company: 2, phone: 3, email: 4, website: 5, github: 6, linkedin: 7,
  mastodon: 8, signal: 9, calendly: 10, ssh: 11, gpgFingerprint: 12, custom: 13, publicKey: 14,
  signature: 15, personaID: 16, issuedDay: 17, color: 18, keyFingerprint: 19, photo: 20,
  seq: 21, minReader: 22, gpgKey: 23, pronouns: 24, title: 25,
});

export const CustomKind = Object.freeze({ text: 0, url: 1, email: 2, phone: 3, key: 4 });

const FLAG_COMPACT = 1n;
const FLAG_PHOTO = 2n;
const FLAG_ALIAS = 4n;
const FLAG_INSECURE_WEBSITE = 8n;
const UINT8_MAX = 0xff;
const UINT32_MAX = 0xffffffff;
const UINT64_MAX = (1n << 64n) - 1n;

function keyName(key) {
  return Object.keys(FieldKey).find((name) => FieldKey[name] === key) || String(key);
}

function isUnsigned(v) {
  return (typeof v === 'number' && Number.isInteger(v) && v >= 0) || (typeof v === 'bigint' && v >= 0n);
}

/** Reads a card from its map, as Model/Card.swift does: unknown keys are
    ignored, known keys with the wrong shape are errors. The insecure-website
    bit moves out of `flags` into `website.insecure`. */
export function cardFromMap(map) {
  if (!(map instanceof Map)) throw new CardError('notAMap');
  const K = FieldKey;
  const fail = (code, key, detail) => { throw new CardError(code, `${code}: ${keyName(key)}`, { key, ...detail }); };
  const text = (key) => {
    if (!map.has(key)) return null;
    const v = map.get(key);
    if (typeof v !== 'string') fail('wrongType', key);
    return v;
  };
  const bytes = (key, lengths) => {
    if (!map.has(key)) return null;
    const v = map.get(key);
    if (!(v instanceof Uint8Array)) fail('wrongType', key);
    if (lengths && !lengths.includes(v.length)) fail('wrongLength', key, { expected: lengths, actual: v.length });
    return v;
  };
  const unsigned = (key, max) => {
    if (!map.has(key)) return null;
    const v = map.get(key);
    if (!isUnsigned(v)) fail('wrongType', key);
    if (v > max) fail('outOfRange', key);
    return v;
  };

  const personaID = bytes(K.personaID, [8]);
  if (!personaID) fail('missing', K.personaID);
  const issuedDay = unsigned(K.issuedDay, UINT32_MAX);
  if (issuedDay === null) fail('missing', K.issuedDay);

  const raw = BigInt(unsigned(K.flags, UINT64_MAX) ?? 0);
  const kept = raw & ~FLAG_INSECURE_WEBSITE;
  const card = {
    flags: kept <= MAX_SAFE ? Number(kept) : kept,
    compact: (raw & FLAG_COMPACT) !== 0n,
    photoAvailable: (raw & FLAG_PHOTO) !== 0n,
    alias: (raw & FLAG_ALIAS) !== 0n,
    name: text(K.name),
    company: text(K.company),
    pronouns: text(K.pronouns),
    title: text(K.title),
    phone: text(K.phone),
    email: text(K.email),
    website: null,
    github: null,
    linkedin: null,
    mastodon: null,
    signal: null,
    calendly: null,
    ssh: null,
    gpgFingerprint: null,
    custom: [],
    publicKey: null,
    signature: null,
    personaID,
    issuedDay: Number(issuedDay),
    color: 0,
    keyFingerprint: null,
    photo: null,
    seq: 0,
    minReader: null,
    gpgKey: null,
  };
  const website = text(K.website);
  // Bit 3 is the website's. The app re-encodes a card to verify it, and with no
  // key 5 it has nowhere to put the bit back, so the same signed card read one
  // way here and another there: refused in both, by the same name.
  if (website === null && (raw & FLAG_INSECURE_WEBSITE) !== 0n) fail('notCanonical', K.flags);
  if (website !== null) card.website = { address: website, insecure: (raw & FLAG_INSECURE_WEBSITE) !== 0n };
  card.github = text(K.github);
  card.linkedin = text(K.linkedin);
  card.mastodon = text(K.mastodon);
  if (map.has(K.signal)) {
    const v = map.get(K.signal);
    if (v instanceof Uint8Array) {
      if (v.length !== 48) fail('wrongLength', K.signal, { expected: [48], actual: v.length });
      card.signal = { username: v };
    } else if (typeof v === 'string') {
      card.signal = { phone: v };
    } else {
      fail('wrongType', K.signal);
    }
  }
  card.calendly = text(K.calendly);
  const ssh = bytes(K.ssh);
  if (ssh) {
    if (ssh.length < 2) fail('wrongLength', K.ssh, { expected: [2], actual: ssh.length });
    card.ssh = { kind: ssh[0], bytes: ssh.slice(1) };
  }
  card.gpgFingerprint = bytes(K.gpgFingerprint, [20, 32]);
  if (map.has(K.custom)) {
    const items = map.get(K.custom);
    if (!Array.isArray(items)) fail('wrongType', K.custom);
    // No custom fields is no key 13; the app's encoder drops an empty array.
    if (items.length === 0) fail('notCanonical', K.custom);
    card.custom = items.map((item) => {
      if (!Array.isArray(item) || item.length !== 3 || typeof item[0] !== 'string'
        || typeof item[1] !== 'string' || !isUnsigned(item[2]) || item[2] > CustomKind.key) {
        fail('badCustomField', K.custom);
      }
      return { label: item[0], value: item[1], kind: Number(item[2]) };
    });
  }
  card.publicKey = bytes(K.publicKey, [32]);
  card.signature = bytes(K.signature, [64]);
  card.color = Number(unsigned(K.color, UINT8_MAX) ?? 0);
  card.keyFingerprint = bytes(K.keyFingerprint, [8]);
  card.photo = bytes(K.photo);
  card.seq = Number(unsigned(K.seq, UINT32_MAX) ?? 0);
  const minReader = unsigned(K.minReader, UINT8_MAX);
  card.minReader = minReader === null ? null : Number(minReader);
  card.gpgKey = bytes(K.gpgKey);
  return card;
}

/** The `minReader` (key 22) this page satisfies; `HB1.readerVersion` in the app. */
export const HB1_READER_VERSION = 1;

/** Throws `newerReader` for a card made for a newer reader. Separate from
    `cardFromMap`, as in the app: the card is well formed, only not for us. */
export function checkReader(card) {
  if (card.minReader !== null && card.minReader > HB1_READER_VERSION) {
    throw new HB1Error('newerReader', 'newer reader', { minReader: card.minReader });
  }
  return card;
}

export function isSigned(card) {
  return card.publicKey !== null && card.signature !== null;
}

/** JPEG starts with the SOI marker; nothing else is shown as a photo. */
export function isJPEG(bytes) {
  return bytes.length >= 2 && bytes[0] === 0xff && bytes[1] === 0xd8;
}

/** Canonical bytes a signature covers: the map without key 15. */
export function signingBytes(map) {
  const copy = new Map(map);
  copy.delete(FieldKey.signature);
  return cborEncode(copy);
}

// MARK: - Signatures (Ed25519 over `hatband-card-v1` || signing bytes)

export const SIGNING_DOMAIN = utf8.encode('hatband-card-v1');
/** RFC 8032 §7.1 test 1, a public key any conforming implementation imports. */
const ED25519_PROBE_KEY = hexDecode('d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a');

function defaultSubtle() {
  return globalThis.crypto && globalThis.crypto.subtle;
}

export async function ed25519Supported(subtle = defaultSubtle()) {
  if (!subtle) return false;
  try {
    await subtle.importKey('raw', ED25519_PROBE_KEY, { name: 'Ed25519' }, false, ['verify']);
    return true;
  } catch {
    return false;
  }
}

/** p = 2^255 - 19, little-endian. */
const ED25519_P = Uint8Array.of(0xed, ...new Array(30).fill(0xff), 0x7f);

/* y-coordinates of the eight points of order dividing 8, sign bit clear:
   libsodium's blocklist less p and p + 1, which fail the y < p test.
   `CardSignature.smallOrderY`, derived in Tests/Fixtures/ed25519_small_order.py. */
const ED25519_SMALL_ORDER_Y = [
  '0000000000000000000000000000000000000000000000000000000000000000',
  '0100000000000000000000000000000000000000000000000000000000000000',
  '26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc05',
  'c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac037a',
  'ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f',
].map(hexDecode);

/** `CardSignature.isAcceptablePublicKey`: a canonical encoding (y < p) of a
    point outside the torsion subgroup. RFC 8032 leaves small-order keys to
    the caller and WebCrypto, like BoringSSL, accepts them; under one,
    S = 0 with R in the same subgroup verifies for every message. */
export function isAcceptablePublicKey(publicKey) {
  if (publicKey.length !== 32) return false;
  const y = Uint8Array.from(publicKey);
  y[31] &= 0x7f;
  let below = false;
  for (let i = 31; i >= 0; i--) {
    if (y[i] !== ED25519_P[i]) {
      below = y[i] < ED25519_P[i];
      break;
    }
  }
  return below && !ED25519_SMALL_ORDER_Y.some((bad) => bytesEqual(bad, y));
}

/** False for anything malformed; never throws, so a hostile card cannot
    make verification fail differently from a forged one. */
export async function verifySignature(publicKey, signature, bytes, subtle = defaultSubtle()) {
  if (!subtle || !isAcceptablePublicKey(publicKey) || signature.length !== 64) return false;
  try {
    const key = await subtle.importKey('raw', publicKey, { name: 'Ed25519' }, false, ['verify']);
    return await subtle.verify({ name: 'Ed25519' }, key, signature, concatBytes(SIGNING_DOMAIN, bytes));
  } catch {
    return false;
  }
}

/** `none` (no key or signature), `unsupported` (browser lacks Ed25519),
    `verified` or `invalid`. */
export async function signatureStatus(card, map, subtle = defaultSubtle()) {
  if (!isSigned(card)) return 'none';
  if (!(await ed25519Supported(subtle))) return 'unsupported';
  return (await verifySignature(card.publicKey, card.signature, signingBytes(map), subtle)) ? 'verified' : 'invalid';
}

export async function sha256(bytes, subtle = defaultSubtle()) {
  return new Uint8Array(await subtle.digest('SHA-256', bytes));
}

// MARK: - Canonical URIs (Interop/CanonicalURI.swift)

const MAILTO_SAFE = new Set(utf8.encode("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~!$'()*+,;:@"));

export function phoneURI(e164) {
  return 'tel:' + e164;
}

/** RFC 6068: bytes outside `unreserved` and `some-delims` are percent-encoded. */
export function emailURI(address) {
  let out = 'mailto:';
  for (const byte of utf8.encode(address)) {
    out += MAILTO_SAFE.has(byte) ? String.fromCharCode(byte) : '%' + hexEncode([byte], true);
  }
  return out;
}

export function websiteURI(address, insecure = false) {
  return (insecure ? 'http://' : 'https://') + address;
}

export function githubURI(user) {
  return 'https://github.com/' + user;
}

export function linkedinURI(slug) {
  return slug.startsWith('company/') ? 'https://www.linkedin.com/' + slug : 'https://www.linkedin.com/in/' + slug;
}

/** The WebFinger account URI and the profile page; null without an `@`.
    One leading `@` is tolerated, as `CanonicalURI.mastodon` does, so `@@host`
    has no user and is no link. */
export function mastodonURI(handle) {
  if (handle.startsWith('@')) handle = handle.slice(1);
  const at = handle.lastIndexOf('@');
  if (at <= 0 || at === handle.length - 1) return null;
  return { account: 'acct:' + handle, profile: `https://${handle.slice(at + 1)}/@${handle.slice(0, at)}` };
}

export function calendlyURI(path) {
  return 'https://calendly.com/' + path;
}

export function gpgFingerprintURI(bytes) {
  return 'OPENPGP4FPR:' + hexEncode(bytes, true);
}

/** `{username: bytes}` or `{phone: e164}`, as stored in key 9. */
export function signalURI(signal) {
  if (signal.username) return 'https://signal.me/#eu/' + base64Encode(signal.username, true);
  return 'https://signal.me/#p/' + signal.phone;
}

// MARK: - Fingerprints and keys

/** GnuPG's display form: groups of four, a double space between the halves. */
export function gpgFingerprintFormatted(bytes) {
  const groups = hexEncode(bytes, true).match(/.{1,4}/g) || [];
  const half = Math.floor(groups.length / 2);
  return groups.slice(0, half).join(' ') + '  ' + groups.slice(half).join(' ');
}

/** Uppercase hex in groups of four, eight groups per line. */
export function keyFingerprintDisplay(bytes) {
  const groups = hexEncode(bytes, true).match(/.{1,4}/g) || [];
  const lines = [];
  for (let i = 0; i < groups.length; i += 8) lines.push(groups.slice(i, i + 8).join(' '));
  return lines.join('\n');
}

export const SSH_KINDS = Object.freeze({
  0x01: { typeName: 'ssh-ed25519', inlineLength: 32 },
  0x02: { typeName: 'ecdsa-sha2-nistp256', curve: 'nistp256', inlineLength: 65 },
  0x03: { typeName: 'ecdsa-sha2-nistp384', curve: 'nistp384', inlineLength: 97 },
  0x04: { typeName: 'ecdsa-sha2-nistp521', curve: 'nistp521', inlineLength: 133 },
  0x10: { typeName: 'ssh-rsa' },
});
export const SSH_KIND_RSA = 0x10;

function sshString(bytes, out) {
  const n = bytes.length;
  out.push((n >>> 24) & 0xff, (n >>> 16) & 0xff, (n >>> 8) & 0xff, n & 0xff);
  for (const b of bytes) out.push(b);
}

/* SEC 2 short Weierstrass curves y² = x³ - 3x + b over GF(p). */
const NIST_CURVES = {
  nistp256: {
    p: 0xffffffff00000001000000000000000000000000ffffffffffffffffffffffffn,
    b: 0x5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604bn,
  },
  nistp384: {
    p: 0xfffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffeffffffff0000000000000000ffffffffn,
    b: 0xb3312fa7e23ee7e4988e056be3f82d19181d9c6efe8141120314088f5013875ac656398d8a2ed19d2a85c8edd3ec2aefn,
  },
  nistp521: {
    p: (1n << 521n) - 1n,
    b: 0x0051953eb9618e1c9a1f929a21a0b68540eea2da725b99b315f3b8b489918ef109e156193951ec7e937b1652c0bd3bb1bf073573df883d2c34f1ef451fd46b503f00n,
  },
};

function bigFromBytes(bytes) {
  let v = 0n;
  for (const b of bytes) v = (v << 8n) | BigInt(b);
  return v;
}

/** An uncompressed SEC 1 point (`04 || x || y`) that lies on the named curve,
    with both coordinates below p: what `SSHKey.checkPoint` asks of CryptoKit. */
export function isOnCurve(curve, point) {
  const c = NIST_CURVES[curve];
  if (!c || point.length % 2 !== 1 || point[0] !== 0x04) return false;
  const n = (point.length - 1) / 2;
  const x = bigFromBytes(point.subarray(1, 1 + n));
  const y = bigFromBytes(point.subarray(1 + n));
  if (x >= c.p || y >= c.p) return false;
  return (y * y - (x * x * x - 3n * x + c.b)) % c.p === 0n;
}

/** `<type> <base64>` rebuilt from the material a card carries (RFC 4253
    §6.6 blob), or null for RSA, unknown kinds and malformed material. An
    ECDSA point must lie on its curve, as the app's `SSHPublicKey` requires,
    so the two vCards and the two displays agree. */
export function sshAuthorizedKeysLine(kind, bytes) {
  const info = SSH_KINDS[kind];
  if (!info || !info.inlineLength || bytes.length !== info.inlineLength) return null;
  if (info.curve && !isOnCurve(info.curve, bytes)) return null;
  const blob = [];
  sshString(utf8.encode(info.typeName), blob);
  if (info.curve) sshString(utf8.encode(info.curve), blob);
  sshString(bytes, blob);
  return info.typeName + ' ' + base64Encode(blob);
}

/** `SHA256:` and unpadded base64, as `ssh-keygen -l` prints it. */
export function sshFingerprintText(sha256Bytes) {
  return 'SHA256:' + base64Encode(sha256Bytes).replace(/=+$/, '');
}

/** What to show for key 11: the authorized_keys line, the RSA fingerprint, or null. */
export function sshDisplay(ssh) {
  if (!ssh) return null;
  if (ssh.kind === SSH_KIND_RSA) return ssh.bytes.length === 32 ? sshFingerprintText(ssh.bytes) : null;
  return sshAuthorizedKeysLine(ssh.kind, ssh.bytes);
}

// MARK: - Day (days since 2020-01-01, proleptic Gregorian)

const EPOCH_YEAR = 2020;
const div = (a, b) => Math.trunc(a / b);

function daysFromCivil(y, m, d) {
  y = m <= 2 ? y - 1 : y;
  const era = div(y >= 0 ? y : y - 399, 400);
  const yoe = y - era * 400;
  const doy = div(153 * (m > 2 ? m - 3 : m + 9) + 2, 5) + d - 1;
  const doe = yoe * 365 + div(yoe, 4) - div(yoe, 100) + doy;
  return era * 146097 + doe - 719468;
}

function civilFromDays(z) {
  z += 719468;
  const era = div(z >= 0 ? z : z - 146096, 146097);
  const doe = z - era * 146097;
  const yoe = div(doe - div(doe, 1460) + div(doe, 36524) - div(doe, 146096), 365);
  const y = yoe + era * 400;
  const doy = doe - (365 * yoe + div(yoe, 4) - div(yoe, 100));
  const mp = div(5 * doy + 2, 153);
  const day = doy - div(153 * mp + 2, 5) + 1;
  const month = mp < 10 ? mp + 3 : mp - 9;
  return { year: month <= 2 ? y + 1 : y, month, day };
}

export function dayToCivil(number) {
  return civilFromDays(number + daysFromCivil(EPOCH_YEAR, 1, 1));
}

export function civilToDay(year, month, day) {
  return daysFromCivil(year, month, day) - daysFromCivil(EPOCH_YEAR, 1, 1);
}

export function isoDate({ year, month, day }) {
  const pad = (n) => String(n).padStart(2, '0');
  return `${year}-${pad(month)}-${pad(day)}`;
}

// MARK: - Palette (Model/Palette.swift; the index is on the wire, so the order is frozen)

export const PALETTE = Object.freeze([
  { name: 'ink', light: '#111111', dark: '#e6e6e6' },
  { name: 'dark blue', light: '#00008b', dark: '#7f7fff' },
  { name: 'bottle green', light: '#0b3d2e', dark: '#5fae8c' },
  { name: 'brass', light: '#8a6d00', dark: '#d4b64a' },
  { name: 'rust', light: '#8a3324', dark: '#d97a63' },
  { name: 'slate', light: '#4a5560', dark: '#a3adb8' },
  { name: 'bog', light: '#4b4a2a', dark: '#b8b47a' },
  { name: 'peat', light: '#4a3728', dark: '#b89078' },
  { name: 'heather', light: '#5b4b7a', dark: '#b6a3d6' },
  { name: 'tram cream', light: '#8c7f4d', dark: '#e8dcb5' },
].map(Object.freeze));

export function paletteIndex(index) {
  return index < PALETTE.length ? index : 0;
}

export function paletteColor(index) {
  return PALETTE[paletteIndex(index)];
}

// MARK: - vCard 3.0 (Interop/VCard.swift)

export const VCARD_FOLD_WIDTH = 75;

/** RFC 2426 §2.4.2 on code points: backslash, comma and semicolon get a
    backslash; every line break becomes the two characters `\n`. The other
    C0 controls except tab, and DEL, are dropped, as `VCard.escape` drops
    them: they are not VALUE-CHARs and some readers break lines on them. */
export function vcardEscape(value) {
  let out = '';
  const chars = [...value];
  for (let i = 0; i < chars.length; i++) {
    const ch = chars[i];
    switch (ch) {
      case '\\': out += '\\\\'; break;
      case ',': out += '\\,'; break;
      case ';': out += '\\;'; break;
      case '\r':
        if (chars[i + 1] === '\n') i++;
        out += '\\n';
        break;
      case '\n': case '\u0085': case '\u2028': case '\u2029': out += '\\n'; break;
      default: {
        const cp = ch.codePointAt(0);
        if ((cp < 0x20 && cp !== 0x09) || cp === 0x7f) break;
        out += ch;
      }
    }
  }
  return out;
}

function utf8Width(cp) {
  return cp < 0x80 ? 1 : cp < 0x800 ? 2 : cp < 0x10000 ? 3 : 4;
}

/** RFC 2425 §5.8.1: continuation lines start with one space, 75 octets a
    line, never splitting a multi-byte character. */
export function vcardFold(line) {
  if (utf8Length(line) <= VCARD_FOLD_WIDTH) return line;
  let out = '';
  let current = 0;
  let limit = VCARD_FOLD_WIDTH;
  for (const ch of line) {
    const width = utf8Width(ch.codePointAt(0));
    if (current + width > limit) {
      out += '\r\n ';
      current = 0;
      limit = VCARD_FOLD_WIDTH - 1;
    }
    out += ch;
    current += width;
  }
  return out;
}

export function vcardPropertyName(name) {
  return name.toUpperCase().replace(/[^A-Z0-9-]/g, '');
}

/** The last word is the family name, a guess Contacts lets the user fix. */
export function vcardNameParts(formattedName) {
  const words = formattedName.split(/\p{White_Space}+/u).filter((w) => w.length > 0);
  if (words.length > 1) return { familyName: words[words.length - 1], givenName: words.slice(0, -1).join(' ') };
  return { familyName: '', givenName: words[0] || '' };
}

/** Lines end in CRLF and fold at 75 octets. Every value is escaped, so no
    input can start a line of its own. */
export function vcardText(v) {
  const lines = ['BEGIN:VCARD', 'VERSION:3.0'];
  lines.push('N:' + [v.familyName || '', v.givenName || '', '', '', ''].map(vcardEscape).join(';'));
  lines.push('FN:' + vcardEscape(v.formattedName || ''));
  if (v.organization != null) lines.push('ORG:' + vcardEscape(v.organization));
  if (v.title != null) lines.push('TITLE:' + vcardEscape(v.title));
  if (v.phone != null) lines.push('TEL;TYPE=CELL:' + vcardEscape(v.phone));
  if (v.email != null) lines.push('EMAIL;TYPE=INTERNET:' + vcardEscape(v.email));
  (v.links || []).forEach((link, i) => {
    lines.push(`item${i + 1}.URL:` + vcardEscape(link.url));
    lines.push(`item${i + 1}.X-ABLabel:` + vcardEscape(link.label));
  });
  if (v.note != null) lines.push('NOTE:' + vcardEscape(v.note));
  if (v.photoJPEG) lines.push('PHOTO;ENCODING=b;TYPE=JPEG:' + base64Encode(v.photoJPEG));
  if (v.pronouns != null) lines.push('X-PRONOUNS:' + vcardEscape(v.pronouns));
  for (const ext of v.extensions || []) lines.push('X-HATBAND-' + vcardPropertyName(ext.name) + ':' + vcardEscape(ext.value));
  lines.push('END:VCARD');
  return lines.map((line) => vcardFold(line) + '\r\n').join('');
}

/** A card as Contacts should see it: the channels as labelled links where
    the allow-list accepts the URI, everything else as text in the note. The
    title is `TITLE`; pronouns are `X-PRONOUNS` and the note's first line, for
    the readers that show no `X-` property. */
export function cardVCard(card) {
  const name = card.name || '';
  const v = { formattedName: name, ...vcardNameParts(name), links: [], extensions: [] };
  if (card.company) v.organization = card.company;
  if (card.title) v.title = card.title;
  if (card.pronouns) v.pronouns = card.pronouns;
  if (card.phone) v.phone = card.phone;
  if (card.email) v.email = card.email;
  const note = [];
  if (card.pronouns) note.push(`Pronouns: ${card.pronouns}`);
  const link = (label, url, text) => {
    if (url && isVCardLink(url)) v.links.push({ label, url });
    else note.push(`${label}: ${text}`);
  };
  if (card.website) link('Website', websiteURI(card.website.address, card.website.insecure), card.website.address);
  if (card.github) link('GitHub', githubURI(card.github), card.github);
  if (card.linkedin) link('LinkedIn', linkedinURI(card.linkedin), card.linkedin);
  if (card.mastodon) {
    const m = mastodonURI(card.mastodon);
    link('Mastodon', m && m.profile, card.mastodon);
  }
  if (card.signal) link('Signal', signalURI(card.signal), card.signal.phone || 'username link');
  if (card.calendly) link('Calendly', calendlyURI(card.calendly), card.calendly);
  if (card.gpgFingerprint) link('GPG', gpgFingerprintURI(card.gpgFingerprint), gpgFingerprintFormatted(card.gpgFingerprint));
  for (const field of card.custom) {
    if (field.kind === CustomKind.url) link(field.label, field.value, field.value);
    else note.push(`${field.label}: ${field.value}`);
  }
  const ssh = sshDisplay(card.ssh);
  if (ssh) note.push(ssh);
  if (note.length) v.note = note.join('\n');
  if (card.photo && isJPEG(card.photo)) v.photoJPEG = card.photo;
  v.extensions.push({ name: 'PERSONA', value: hexEncode(card.personaID) });
  if (card.publicKey) v.extensions.push({ name: 'KEY', value: base64Encode(card.publicKey) });
  v.extensions.push({ name: 'ISSUED-DAY', value: String(card.issuedDay) });
  if (card.seq) v.extensions.push({ name: 'SEQ', value: String(card.seq) });
  return vcardText(v);
}

// MARK: - Text checks (Validate/TextCheck.swift, Validate/Confusables.swift)

const UNASSIGNED = /^[\p{Cn}\p{Co}\p{Cs}]$/u;
const WHITESPACE = /^\p{White_Space}$/u;

/** Why a code point is never allowed in card text or a URL, or null. */
export function textProblem(cp) {
  if (cp <= 0x1f || (cp >= 0x7f && cp <= 0x9f)) return 'control character';
  if (cp === 0x061c || cp === 0x200e || cp === 0x200f || (cp >= 0x202a && cp <= 0x202e) || (cp >= 0x2066 && cp <= 0x2069)) {
    return 'bidirectional control character';
  }
  if (cp === 0x00ad || cp === 0x034f || cp === 0x180e || (cp >= 0x200b && cp <= 0x200d) || cp === 0x2028 || cp === 0x2029
    || (cp >= 0x2060 && cp <= 0x2064) || (cp >= 0x206a && cp <= 0x206f) || cp === 0xfeff
    || (cp >= 0xfff9 && cp <= 0xfffb) || (cp >= 0xe0000 && cp <= 0xe007f)) {
    return 'invisible character';
  }
  if (UNASSIGNED.test(String.fromCodePoint(cp))) return 'unassigned or private-use character';
  return null;
}

export function textProblemIn(text) {
  for (const ch of text) {
    const problem = textProblem(ch.codePointAt(0));
    if (problem) return problem;
  }
  return null;
}

/* The ASCII a code point is routinely mistaken for: Cyrillic, Greek, a few
   Latin and Armenian forms, the fullwidth block, dots and slashes. */
const LOOKALIKES = {
  0x0430: 'a', 0x0435: 'e', 0x043e: 'o', 0x0440: 'p', 0x0441: 'c', 0x0443: 'y', 0x0445: 'x', 0x0455: 's',
  0x0456: 'i', 0x0458: 'j', 0x04bb: 'h', 0x04cf: 'l', 0x0501: 'd', 0x051b: 'q', 0x051d: 'w',
  0x0410: 'A', 0x0412: 'B', 0x0415: 'E', 0x0417: '3', 0x041a: 'K', 0x041c: 'M', 0x041d: 'H', 0x041e: 'O',
  0x0420: 'P', 0x0421: 'C', 0x0422: 'T', 0x0423: 'Y', 0x0425: 'X', 0x0405: 'S', 0x0406: 'I', 0x0408: 'J',
  0x04ba: 'H', 0x04c0: 'I', 0x0500: 'D', 0x051a: 'Q', 0x051c: 'W',
  0x03b1: 'a', 0x03b9: 'i', 0x03ba: 'k', 0x03bd: 'v', 0x03bf: 'o', 0x03c1: 'p', 0x03c4: 't', 0x03c5: 'u',
  0x03c7: 'x', 0x03c9: 'w', 0x03f2: 'c', 0x03f3: 'j',
  0x0391: 'A', 0x0392: 'B', 0x0395: 'E', 0x0396: 'Z', 0x0397: 'H', 0x0399: 'I', 0x039a: 'K', 0x039c: 'M',
  0x039d: 'N', 0x039f: 'O', 0x03a1: 'P', 0x03a4: 'T', 0x03a5: 'Y', 0x03a7: 'X',
  0x0131: 'i', 0x017f: 's', 0x0237: 'j', 0x0261: 'g', 0x2113: 'l', 0x212a: 'K',
  0x0570: 'h', 0x0578: 'n', 0x057d: 'u', 0x0585: 'o', 0x054f: 'S', 0x0555: 'O',
  0x3000: ' ', 0x2024: '.', 0x3002: '.', 0x2044: '/', 0x2215: '/',
};

export function asciiLookalike(cp) {
  if (cp >= 0xff01 && cp <= 0xff5e) return String.fromCharCode(cp - 0xfee0);
  return LOOKALIKES[cp] || null;
}

/** The text with well-known look-alikes replaced by the ASCII they imitate,
    or null when it has none. */
export function looksLikeASCII(text) {
  let out = '';
  let changed = false;
  for (const ch of text) {
    const ascii = asciiLookalike(ch.codePointAt(0));
    if (ascii) changed = true;
    out += ascii || ch;
  }
  return changed ? out : null;
}

// MARK: - Verdicts and the URL allow-list (Validate/URLPolicy.swift)

export const OK = Object.freeze({ kind: 'ok' });
export const warning = (message) => ({ kind: 'warning', message });
export const reject = (message) => ({ kind: 'reject', message });
export const isAccepted = (verdict) => verdict.kind !== 'reject';

/** The more severe of two; two warnings keep both messages. */
export function mergeVerdicts(a, b) {
  if (a.kind === 'reject') return a;
  if (b.kind === 'reject') return b;
  if (a.kind === 'warning' && b.kind === 'warning') return warning(a.message + '; ' + b.message);
  if (a.kind === 'warning') return a;
  return b;
}

const LABEL_BYTE = /^[A-Za-z0-9-]+$/;

/** A host the page will accept: ASCII labels per RFC 1123. Raw non-ASCII is
    rejected, naming the ASCII host it resembles. An `xn--` label warns here and
    is refused a link by `isTappable`; the app is stricter still and drops the
    field outright, which `README.md` records. */
export function domainVerdict(host) {
  if (host.length === 0) return reject('empty host');
  if (utf8Length(host) > 253) return reject('host over 253 bytes');
  const problem = textProblemIn(host);
  if (problem) return reject(problem);
  if (/[^\x00-\x7f]/.test(host)) {
    const skeleton = looksLikeASCII(host);
    return reject(skeleton ? `non-ASCII host, looks like “${skeleton}”` : 'non-ASCII host');
  }
  let punycode = false;
  const labels = host.split('.');
  for (const label of labels) {
    if (label.length === 0 || label.length > 63 || label.startsWith('-') || label.endsWith('-') || !LABEL_BYTE.test(label)) {
      return reject('invalid host label');
    }
    if (label.length > 4 && label.slice(0, 4).toLowerCase() === 'xn--') punycode = true;
  }
  if (isNumberLabel(labels[labels.length - 1])) return reject('IP address');
  return punycode ? warning('punycode host label') : OK;
}

/** `Confusables.isNumber`: RFC 3696 §2 (a top-level label is never all
    digits) and the WHATWG "ends in a number" rule, so `127.0.0.1`,
    `2130706433`, `0x7f000001` and `0177.0.0.1` are all an IP address. */
function isNumberLabel(label) {
  return /^[0-9]*$/.test(label) || /^0[xX][0-9A-Fa-f]*$/.test(label);
}

export const URL_MAX_BYTES = 2048;
const TAPPABLE_SCHEMES = new Set(['https', 'http', 'mailto', 'tel']);
const SCHEME = /^[A-Za-z][A-Za-z0-9+.-]*$/;
const TAIL_BYTE = /^[A-Za-z0-9\-._~:/?#[\]@!$&'()*+,;=%]$/;
const ATEXT_OR_DOT = /^[A-Za-z0-9!#$%&'*+\-=?^_`{|}~.]+$/;

/** RFC 3986 §3.1, lowercased; null when the text does not start with one. */
export function urlScheme(url) {
  const colon = url.indexOf(':');
  if (colon <= 0) return null;
  const head = url.slice(0, colon);
  return SCHEME.test(head) ? head.toLowerCase() : null;
}

/** `https` is fine; `http` warns; `mailto`, `tel`, `acct` and `OPENPGP4FPR`
    must parse as such. Everything else is rejected, including any URL with
    userinfo, whitespace or a hidden character. */
export function urlVerdict(url) {
  if (utf8Length(url) > URL_MAX_BYTES) return reject(`over ${URL_MAX_BYTES} bytes`);
  for (const ch of url) {
    const cp = ch.codePointAt(0);
    const problem = textProblem(cp);
    if (problem) return reject(problem);
    if (WHITESPACE.test(ch)) return reject('whitespace');
  }
  const scheme = urlScheme(url);
  if (scheme === null) return reject('missing scheme');
  const rest = url.slice(scheme.length + 1);
  switch (scheme) {
    case 'https': return webVerdict(rest);
    case 'http': return mergeVerdicts(webVerdict(rest), warning('not encrypted'));
    case 'mailto': return mailtoVerdict(rest);
    case 'tel': return isE164(rest.replace(/[-.()]/g, '')) ? OK : reject('not an E.164 number');
    case 'acct': return addressVerdict(rest, 'not an acct address');
    case 'openpgp4fpr': return /^([0-9A-Fa-f]{40}|[0-9A-Fa-f]{64})$/.test(rest) ? OK : reject('not an OpenPGP fingerprint');
    default: return reject('scheme not allowed: ' + scheme.slice(0, 32));
  }
}

/** The host a link goes to, shown beside it so a label cannot disguise the
    destination. Empty for `tel:`. */
export function hostOf(uri) {
  const web = /^https?:\/\/([^/?#]+)/i.exec(uri);
  if (web) return web[1].toLowerCase();
  const mail = /^mailto:([^?]*)/i.exec(uri);
  if (mail) {
    // The address is percent-encoded (RFC 6068 §2), and the host is judged as
    // the address it spells: `a@%78n--…` is an `xn--` host.
    const address = percentDecoded(mail[1]);
    if (address === null) return '';
    const at = address.lastIndexOf('@');
    return at < 0 ? '' : address.slice(at + 1).toLowerCase();
  }
  return '';
}

/** Whether any label is punycode, and so renders as characters other than the
    ones written here. */
export function hasPunycodeLabel(host) {
  return host.split('.').some((label) => label.length > 4 && label.slice(0, 4).toLowerCase() === 'xn--');
}

/** Accepted and openable by the system: what the page may render as a link.
 *
 * A punycode host is never one. The app decodes each `xn--` label and refuses
 * the ones that spell an ASCII domain in other scripts, but that is four
 * hundred lines of confusables table and a second copy of security logic to
 * keep in step. The page is what a recipient without the app sees, so it takes
 * the blunter rule instead: show the host as written, never as a link. The cost
 * is that an honest internationalised domain is also not a link; it still
 * displays, and the reader can see exactly what it says. */
export function isTappable(url) {
  if (!isAccepted(urlVerdict(url))) return false;
  const scheme = urlScheme(url);
  if (scheme === null || !TAPPABLE_SCHEMES.has(scheme)) return false;
  return !hasPunycodeLabel(hostOf(url));
}

/** What the vCard may carry as a labelled URL: accepted, and under
    `isTappable`'s punycode rule, so an `xn--` host lands in the note as text
    and never becomes a link in Contacts. Not its scheme rule: a GPG
    fingerprint stays an `OPENPGP4FPR:` link, as the app's vCard writes it. */
export function isVCardLink(url) {
  return isAccepted(urlVerdict(url)) && !hasPunycodeLabel(hostOf(url));
}

function webVerdict(rest) {
  if (!rest.startsWith('//')) return reject('malformed URL');
  const after = rest.slice(2);
  const end = after.search(/[/?#]/);
  const authority = end < 0 ? after : after.slice(0, end);
  if (authority.includes('@')) return reject('userinfo in URL');
  const colon = authority.indexOf(':');
  const host = colon < 0 ? authority : authority.slice(0, colon);
  const hostVerdict = domainVerdict(host);
  if (!isAccepted(hostVerdict)) return hostVerdict;
  if (colon >= 0) {
    const port = authority.slice(colon + 1);
    if (!/^[0-9]{1,5}$/.test(port) || Number(port) < 1 || Number(port) > 65535) return reject('invalid port');
  }
  return mergeVerdicts(hostVerdict, tailVerdict(end < 0 ? '' : after.slice(end)));
}

/** RFC 6068: one address, then optional header fields after `?`. */
const MAILTO_HEADERS = new Set(['subject', 'body']);

/** RFC 6068: one address, then header fields after `?`, each named in
    `MAILTO_HEADERS`. Mirrors `URLPolicy.mailto`, which this had drifted from
    in two ways: the address was judged raw, so `a%2Fb@c` read as valid atext
    where the app decodes it and refuses the `/`; and any header was allowed,
    so `?to=` could add a recipient the card never showed. */
function mailtoVerdict(rest) {
  const end = rest.indexOf('?');
  const verdict = encodedAddressVerdict(end < 0 ? rest : rest.slice(0, end), 'not an email address');
  if (!isAccepted(verdict)) return verdict;
  const tail = tailVerdict(end < 0 ? '' : rest.slice(end));
  if (!isAccepted(tail)) return tail;
  if (end >= 0) {
    for (const field of rest.slice(end + 1).split('&')) {
      if (field === '') continue;
      const name = percentDecoded(field.split('=')[0]);
      if (name === null || !MAILTO_HEADERS.has(name.toLowerCase())) {
        return reject('mailto header not allowed');
      }
    }
  }
  return mergeVerdicts(verdict, tail);
}

/** RFC 6068 §2: the address is percent-encoded, so `first%2Blast@x.ie` is
    `first+last@x.ie` and `a%0D%0A@b` hides a CRLF. Decoded, it takes the scan
    the raw text had, then is judged as the address it spells. */
function encodedAddressVerdict(text, failure) {
  const decoded = percentDecoded(text);
  if (decoded === null) return reject('bad percent-encoding');
  const problem = textProblemIn(decoded);
  if (problem) return reject(problem);
  if (/\s/.test(decoded)) return reject('whitespace');
  return addressVerdict(decoded, failure);
}

const utf8Lenient = new TextDecoder('utf-8', { ignoreBOM: true });

/** Each `%XX` replaced by its octet and the octets read as UTF-8, as Swift's
    `String(decoding:as:)` reads them: `%E2%80%AE` is U+202E, not three
    Latin-1 letters. Null for a `%` that starts no triplet. */
function percentDecoded(text) {
  const bytes = utf8.encode(text);
  const out = new Uint8Array(bytes.length);
  let n = 0;
  for (let i = 0; i < bytes.length; i++) {
    if (bytes[i] !== 0x25) {
      out[n++] = bytes[i];
      continue;
    }
    const high = hexValue(bytes[i + 1]);
    const low = hexValue(bytes[i + 2]);
    if (high < 0 || low < 0) return null;
    out[n++] = (high << 4) | low;
    i += 2;
  }
  return utf8Lenient.decode(out.subarray(0, n));
}

function hexValue(b) {
  if (b >= 0x30 && b <= 0x39) return b - 0x30;
  if (b >= 0x41 && b <= 0x46) return b - 0x41 + 10;
  if (b >= 0x61 && b <= 0x66) return b - 0x61 + 10;
  return -1;
}

/** `local@host`: an RFC 5322 dot-atom of at most 64 bytes and a host that
    passes `domainVerdict`. Non-ASCII local parts are rejected. */
export function addressVerdict(text, failure) {
  const at = text.indexOf('@');
  if (at < 0 || text.lastIndexOf('@') !== at) return reject(failure);
  const local = text.slice(0, at);
  if (/[^\x00-\x7f]/.test(local)) return reject('non-ASCII character');
  if (local.length < 1 || local.length > 64 || !ATEXT_OR_DOT.test(local)
    || local.startsWith('.') || local.endsWith('.') || local.includes('..')) {
    return reject(failure);
  }
  return domainVerdict(text.slice(at + 1));
}

/** RFC 3966 global number: `+` and 2–15 digits, the first non-zero. */
export function isE164(text) {
  return /^\+[1-9][0-9]{1,14}$/.test(text);
}

/** Path, query and fragment: RFC 3986 characters, valid percent triplets,
    and any non-ASCII that passed the scan (an IRI). What the triplets encode
    gets the scan the raw text had, as `URLPolicy.tail` gives it: `%00`,
    `%0D%0A` and `%E2%80%AE` hide the same things. */
function tailVerdict(text) {
  const chars = [...text];
  for (let i = 0; i < chars.length; i++) {
    const ch = chars[i];
    if (ch === '%') {
      if (i + 2 >= chars.length || !/^[0-9A-Fa-f]$/.test(chars[i + 1]) || !/^[0-9A-Fa-f]$/.test(chars[i + 2])) {
        return reject('bad percent-encoding');
      }
      i += 2;
      continue;
    }
    if (ch.codePointAt(0) < 0x80 && !TAIL_BYTE.test(ch)) return reject('invalid character in URL');
  }
  const problem = textProblemIn(percentDecoded(text));
  return problem ? reject(problem) : OK;
}
