import { test } from 'node:test';
import assert from 'node:assert/strict';
import { domainVerdict, hasPunycodeLabel, hostOf, isE164, isTappable, looksLikeASCII, OK, reject, textProblem, URL_MAX_BYTES, urlScheme, urlVerdict, warning } from '../src/hb1.js';

const fp40 = 'D8692E4DD0D4B4C7A1E30A1F3F1B2C4D5E6F7A8B';
const fp64 = fp40 + '0123456789ABCDEF01234567';
const check = (cases) => { for (const [url, verdict] of cases) assert.deepEqual(urlVerdict(url), verdict, url); };

test('accepts web links, http with a warning', () => check([
  ['https://github.com', OK], ['https://github.com/', OK], ['https://github.com/lbloom?tab=repositories#top', OK],
  ['HTTPS://GitHub.com', OK], ['https://host:443', OK], ['https://host:1', OK], ['https://host:65535/x', OK],
  ['https://example.com/a%2Fb%20c', OK], ['https://example.com/Straße', OK], ["https://example.com/~bloom/(1),2;3=4&5+6*7!8$9'", OK],
  ['https://de.wikipedia.org/wiki/Ulysses_(Roman)', OK], ['https://signal.me/#p/+1555', OK], ['https://signal.me/#eu/abc-_=', OK],
  ['https://matrix.to/#/@bloom:example.ie', OK],
  ['http://example.com', warning('not encrypted')], ['HTTP://example.com/x', warning('not encrypted')],
  ['https://xn--mnchen-3ya.de', warning('punycode host label')], ['http://xn--mnchen-3ya.de', warning('punycode host label; not encrypted')],
]));

test('rejects other schemes', () => check([
  ['javascript:alert(1)', reject('scheme not allowed: javascript')], ['JAVASCRIPT:alert(1)', reject('scheme not allowed: javascript')],
  ['JAVASCRIPT:', reject('scheme not allowed: javascript')], ['data:text/html,<script>', reject('scheme not allowed: data')],
  ['file:///etc/passwd', reject('scheme not allowed: file')], ['ftp://example.com', reject('scheme not allowed: ftp')],
  ['sgnl://signal.me/#p/+1555', reject('scheme not allowed: sgnl')], ['ssh://git@github.com', reject('scheme not allowed: ssh')],
  ['xmpp:a@b', reject('scheme not allowed: xmpp')], ['hatband:x', reject('scheme not allowed: hatband')], ['a+b-c.d:x', reject('scheme not allowed: a+b-c.d')],
  ['example.com', reject('missing scheme')], ['//example.com', reject('missing scheme')], ['', reject('missing scheme')], [':', reject('missing scheme')],
  ['1http://x', reject('missing scheme')], ['example.com/path:80', reject('missing scheme')], ['ht tp://x', reject('whitespace')],
  ['z'.repeat(100) + ':', reject('scheme not allowed: ' + 'z'.repeat(32))],
]));

test('rejects hidden characters', () => check([
  [' https://x', reject('whitespace')], ['https://x ', reject('whitespace')], ['https://exam ple.com', reject('whitespace')],
  ['https://example.com/path with space', reject('whitespace')], ['https://x .com', reject('whitespace')], ['https://x　.com', reject('whitespace')],
  ['https://x\n', reject('control character')], ['https://x\0', reject('control character')], ['https://x​.com', reject('invisible character')],
  ['https://x﻿.com', reject('invisible character')], ['https://x‮', reject('bidirectional control character')],
  ['https://x', reject('unassigned or private-use character')], ['https://x﷐', reject('unassigned or private-use character')],
]));

test('rejects bad authorities', () => check([
  ['https://user:pw@host', reject('userinfo in URL')], ['https://user@host', reject('userinfo in URL')], ['https://@host', reject('userinfo in URL')],
  ['https://host:0', reject('invalid port')], ['https://host:65536', reject('invalid port')], ['https://host:', reject('invalid port')],
  ['https://host:4a', reject('invalid port')], ['https://host:443:1', reject('invalid port')], ['https://host:123456', reject('invalid port')],
  ['https://[::1]', reject('invalid host label')], ['https://[::1]:443', reject('invalid host label')],
  ['https://', reject('empty host')], ['https:///path', reject('empty host')], ['https://?q', reject('empty host')],
  ['https:example.com', reject('malformed URL')], ['https:/example.com', reject('malformed URL')], ['https:', reject('malformed URL')],
  ['https://gіthub.com', reject('non-ASCII host, looks like “github.com”')], ['https://аpple.com/', reject('non-ASCII host, looks like “apple.com”')],
  ['https://münchen.de', reject('non-ASCII host')], ['https://-example.com', reject('invalid host label')], ['https://example-.com', reject('invalid host label')],
  ['https://example..com', reject('invalid host label')], ['https://.example.com', reject('invalid host label')], ['https://example.com.', reject('invalid host label')],
  ['https://ex_ample.com', reject('invalid host label')], ['https://example.com\\evil', reject('invalid host label')],
  ['https://' + 'a'.repeat(254), reject('host over 253 bytes')], ['https://' + 'a'.repeat(64) + '.com', reject('invalid host label')],
]));

/* `Confusables.isNumber`: a last label that is all digits, or `0x` and hex, is
   an address a browser resolves, whatever the other labels say. The page used
   to link `https://127.0.0.1` while the app refused it. */
test('refuses an IP address in any spelling', () => {
  for (const host of ['127.0.0.1', '2130706433', '0x7f000001', '0X7F000001', '0177.0.0.1', '256.256.256.256', 'example.123', '10.0.0.0x1', 'a.0x']) {
    assert.deepEqual(urlVerdict('https://' + host), reject('IP address'), host);
    assert.deepEqual(urlVerdict('http://' + host + ':8080/path'), reject('IP address'), host);
    assert.deepEqual(urlVerdict('mailto:a@' + host), reject('IP address'), host);
    assert.deepEqual(urlVerdict('acct:a@' + host), reject('IP address'), host);
    assert.deepEqual(domainVerdict(host), reject('IP address'), host);
    assert.equal(isTappable('https://' + host), false, host);
  }
  // A number anywhere but the last label is an ordinary name.
  for (const host of ['127.0.0.1.example', '0x7f.example', '1password.com', 'example.c0m', '0xfg']) {
    assert.deepEqual(domainVerdict(host), OK, host);
  }
});

/* `URLPolicy.tail`: the triplets are decoded and scanned like the raw text, so
   an escaped override or NUL hides nothing. Decoding is UTF-8, so `%E2%80%AE`
   is named for what it is. */
test('judges what percent-encoding spells in a path or query', () => check([
  ['https://example.com/%E2%80%AE', reject('bidirectional control character')],
  ['https://example.com/a?b=%E2%80%AEfdp.exe', reject('bidirectional control character')],
  ['https://example.com/%00', reject('control character')], ['https://example.com/#%7F', reject('control character')],
  ['https://example.com/%e2%80%8b', reject('invisible character')], ['https://example.com/%C2%85', reject('control character')],
  ['mailto:a@b.ie?body=x%0D%0ABcc:%20evil@x', reject('control character')], ['mailto:a@b.ie?subject=%E2%80%AE', reject('bidirectional control character')],
  ['https://example.com/a%20b', OK], ['https://example.com/a%2Fb', OK], ['https://example.com/caf%C3%A9', OK],
  ['https://example.com/%FF', OK], ['mailto:a@b.ie?body=one%20line', OK],
]));

/* The host beside a mailto link is the host of the address it spells (RFC 6068
   §2). Read raw, `%78n--` was not `xn--`, so a punycode host became a link. */
test('the host of a mailto link is read decoded', () => {
  assert.equal(hostOf('mailto:a@%78n--80ak6aa92e.com'), 'xn--80ak6aa92e.com');
  assert.equal(isTappable('mailto:a@%78n--80ak6aa92e.com'), false);
  assert.equal(isTappable('mailto:a@%58N--80ak6aa92e.com'), false);
  assert.equal(hostOf('mailto:first%2Blast@Example.IE?subject=x'), 'example.ie');
  assert.equal(isTappable('mailto:first%2Blast@example.ie'), true);
  assert.equal(hostOf('mailto:a@b%zz'), '');
});

test('rejects bad paths', () => check([
  ['https://example.com/<script>', reject('invalid character in URL')], ['https://example.com/"', reject('invalid character in URL')],
  ['https://example.com/a|b', reject('invalid character in URL')], ['https://example.com/a\\b', reject('invalid character in URL')],
  ['https://example.com/a^b', reject('invalid character in URL')], ['https://example.com/a`b', reject('invalid character in URL')],
  ['https://example.com/{a}', reject('invalid character in URL')], ['https://example.com/%zz', reject('bad percent-encoding')],
  ['https://example.com/%2', reject('bad percent-encoding')], ['https://example.com/%', reject('bad percent-encoding')],
  ['https://example.com/?%G0', reject('bad percent-encoding')],
]));

test('refuses a mailto header the card never showed', () => check([
  // RFC 6068 allows only these two, and the app has always enforced it. The site accepted any
  // header, so `?to=` could add a recipient: a reader taps expecting to mail one person and
  // gets a draft addressed to two.
  ['mailto:a@b?to=harvester@evil.example', reject('mailto header not allowed')],
  ['mailto:a@b?cc=harvester@evil.example', reject('mailto header not allowed')],
  ['mailto:a@b?bcc=harvester@evil.example', reject('mailto header not allowed')],
  ['mailto:a@b?from=someone@else.example', reject('mailto header not allowed')],
  ['mailto:a@b?SUBJECT=x', OK], ['mailto:a@b?%73ubject=x', OK],
  ['mailto:a@b?subject=x&body=y', OK], ['mailto:a@b?subject=x&to=z@w', reject('mailto header not allowed')],
]));

test('decodes a mailto address before judging it', () => check([
  // `%` is atext in a local part, so a raw check reads the encoding as valid and never sees what
  // it spells. `URLPolicy.mailto` decodes first; so does this now.
  ['mailto:a%2Fb@example.ie', reject('not an email address')],
  ['mailto:a%0D%0A@example.ie', reject('control character')],
  ['mailto:first%2Blast@example.ie', OK],
  ['mailto:a%20b@example.ie', reject('whitespace')],
]));

test('judges mailto', () => check([
  ['mailto:a@b', OK], ['mailto:a@b?subject=x', OK], ['mailto:a@b?subject=x&body=y%20z', OK], ['mailto:henry.flower@example.ie', OK],
  ['mailto:henry+flower@example.ie', OK], ['MAILTO:A@B', OK], ['mailto:a@xn--mnchen-3ya.de', warning('punycode host label')],
  ['mailto:a@b?subject=x y', reject('whitespace')], ['mailto:a', reject('not an email address')], ['mailto:', reject('not an email address')],
  ['mailto:a@b@c', reject('not an email address')], ['mailto:@b', reject('not an email address')], ['mailto:.a@b', reject('not an email address')],
  ['mailto:a.@b', reject('not an email address')], ['mailto:a..b@c', reject('not an email address')], ['mailto://a@b', reject('not an email address')],
  ['mailto:a(b)@c', reject('not an email address')], ['mailto:"a"@c', reject('not an email address')], ['mailto:a@', reject('empty host')],
  ['mailto:a@-b', reject('invalid host label')], ['mailto:a@b?%zz', reject('bad percent-encoding')], ['mailto:ünï@b', reject('non-ASCII character')],
  ['mailto:a@münchen.de', reject('non-ASCII host')], ['mailto:a@gіthub.com', reject('non-ASCII host, looks like “github.com”')],
  ['mailto:' + 'a'.repeat(65) + '@b', reject('not an email address')],
]));

test('judges tel', () => check([
  ['tel:+1-555', OK], ['tel:+15551234567', OK], ['tel:+353871234567', OK], ['tel:+1(555)123.4567', OK], ['tel:+123456789012345', OK],
  ['TEL:+1555', OK], ['tel:+12', OK], ['tel:+1 555', reject('whitespace')], ['tel:5551234', reject('not an E.164 number')],
  ['tel:+0123', reject('not an E.164 number')], ['tel:+1', reject('not an E.164 number')], ['tel:+1234567890123456', reject('not an E.164 number')],
  ['tel:+1-555;ext=1', reject('not an E.164 number')], ['tel:++1555', reject('not an E.164 number')], ['tel:+1555x', reject('not an E.164 number')],
  ['tel:', reject('not an E.164 number')], ['tel:＋１５５５', reject('not an E.164 number')],
]));

test('judges acct and OpenPGP fingerprints, neither tappable', () => {
  check([
    ['acct:bloom@merveilles.town', OK], ['acct:henry_flower@example.ie', OK], ['acct:bloom', reject('not an acct address')],
    ['acct:@x', reject('not an acct address')], ['acct:bloom@', reject('empty host')],
    ['acct:bloom@mаstodon.social', reject('non-ASCII host, looks like “mastodon.social”')],
    ['OPENPGP4FPR:' + fp40, OK], ['openpgp4fpr:' + fp40.toLowerCase(), OK], ['OPENPGP4FPR:' + fp64, OK],
    ['OPENPGP4FPR:' + fp40.slice(0, -1), reject('not an OpenPGP fingerprint')], ['OPENPGP4FPR:' + fp40 + '0', reject('not an OpenPGP fingerprint')],
    ['OPENPGP4FPR:' + fp40.slice(0, -1) + 'G', reject('not an OpenPGP fingerprint')], ['OPENPGP4FPR:', reject('not an OpenPGP fingerprint')],
    ['OPENPGP4FPR:' + fp40 + ' ', reject('whitespace')],
  ]);
  assert.equal(isTappable('OPENPGP4FPR:' + fp40), false);
  assert.equal(isTappable('acct:bloom@merveilles.town'), false);
});

test('decides tappability', () => {
  for (const [url, tappable] of [
    ['https://github.com', true], ['http://example.com', true], ['mailto:a@b', true], ['tel:+1555', true],
    ['acct:bloom@merveilles.town', false], ['javascript:alert(1)', false], ['https://gіthub.com', false], ['https://user@host', false],
    ['', false], [' https://x', false], ['github.com', false], ['data:text/html,<script>', false], ['https://signal.me/#eu/abc-_=', true],
  ]) assert.equal(isTappable(url), tappable, url);
});

/* The app punycode-decodes every label and refuses the ones spelling an ASCII
   domain in another script. The page does not carry that table, so it takes the
   blunter rule: an xn-- host is shown as written and never linked. These are the
   hosts the app rejects outright -- аррӏе.com, pаypal, Ωmega, a zero-width space,
   and a label that is not valid punycode at all. */
test('a punycode host is never tappable', () => {
  for (const host of [
    'xn--80ak6aa92e.com', 'xn--pypal-4ve.com', 'xn--mega-ukd.com', 'xn--ab-g1t.com', 'xn--b.com',
    'xn--mnchen-3ya.de',
  ]) {
    assert.ok(hasPunycodeLabel(host), host);
    assert.equal(isTappable('https://' + host), false, 'https ' + host);
    assert.equal(isTappable('mailto:a@' + host), false, 'mailto ' + host);
    assert.equal(isTappable('https://' + host + ':8443/path?q=1'), false, 'port and path ' + host);
    // Still accepted, so the row renders -- as text, with the host as written.
    assert.equal(domainVerdict(host).kind, 'warning', host);
  }
  // A subdomain carrying it counts too, and an honest ASCII host is untouched.
  assert.equal(isTappable('https://xn--80ak6aa92e.example.com'), false);
  assert.ok(!hasPunycodeLabel('example.com'));
  assert.ok(!hasPunycodeLabel('xn--.com'), 'too short to be a punycode label');
  assert.equal(isTappable('https://example.com'), true);
});

test('the byte cap comes first', () => {
  const prefix = 'https://example.com/';
  const exact = prefix + 'a'.repeat(URL_MAX_BYTES - prefix.length);
  assert.deepEqual(urlVerdict(exact), OK);
  assert.deepEqual(urlVerdict(exact + 'a'), reject('over 2048 bytes'));
  const multibyte = prefix + 'a'.repeat(URL_MAX_BYTES - prefix.length - 1) + 'é';
  assert.deepEqual(urlVerdict(multibyte), reject('over 2048 bytes'));
  assert.deepEqual(urlVerdict('‮'.repeat(1000)), reject('over 2048 bytes'));
});

test('scheme parsing, E.164, hosts and look-alikes', () => {
  assert.equal(urlScheme('https://x'), 'https');
  assert.equal(urlScheme('HTTPS://x'), 'https');
  assert.equal(urlScheme('a+b-c.d:'), 'a+b-c.d');
  for (const bad of ['+a:', 'a b:', 'a/b:', ':x', '']) assert.equal(urlScheme(bad), null);
  for (const good of ['+12', '+123456789012345']) assert.ok(isE164(good));
  for (const bad of ['+1', '+1234567890123456', '+0', '12', '', '+', '+-1', '+1 2']) assert.ok(!isE164(bad));
  assert.deepEqual(domainVerdict('GitHub.COM'), OK);
  assert.deepEqual(domainVerdict('xn--'), reject('invalid host label'));
  assert.deepEqual(domainVerdict('xn-ab'), OK);
  assert.deepEqual(domainVerdict('XN--a'), warning('punycode host label'));
  assert.equal(looksLikeASCII('gіthub'), 'github');
  assert.equal(looksLikeASCII('ｇithub。com'), 'github.com');
  assert.equal(looksLikeASCII('plain'), null);
  assert.equal(textProblem(0x41), null);
  assert.equal(textProblem(0x85), 'control character');
  assert.equal(textProblem(0xe0001), 'invisible character');
  assert.equal(textProblem(0xd800), 'unassigned or private-use character');
  assert.equal(textProblem(0x10fffe), 'unassigned or private-use character');
});
