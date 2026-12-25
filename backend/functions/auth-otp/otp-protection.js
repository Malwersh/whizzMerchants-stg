'use strict';

const {createHmac, randomUUID} = require('node:crypto');

const minute = 60_000;
const day = 24 * 60 * minute;
const challengeLifetime = 3 * minute;
const limits = {
  OTP_SEND_COOLDOWN_SECONDS: 60,
  OTP_SEND_LIMIT_15_MIN: 5,
  OTP_SEND_LIMIT_HOUR: 10,
  OTP_SEND_LIMIT_DAY: 20,
  OTP_WRONG_LIMIT_15_MIN: 10,
  OTP_WRONG_BLOCK_SECONDS: 900,
};

function policyValue(env, name) {
  const value = env[name] === undefined ? limits[name] : Number(env[name]);
  if (!Number.isSafeInteger(value) || value < 1 || value > 1000) {
    throw new Error('OTP_POLICY_UNAVAILABLE');
  }
  return value;
}

function asciiDigits(value) {
  return String(value ?? '').replace(/[٠-٩۰-۹]/g, (digit) =>
    String(digit.charCodeAt(0) - (digit.charCodeAt(0) >= 1776 ? 1776 : 1632)));
}

function normalizePhone(value) {
  const phone = asciiDigits(value).replace(/[\s()-]/g, '')
    .replace(/^(?:\+964|00964|964|0)/, '');
  return /^7\d{9}$/.test(phone) ? '+964' + phone : null;
}

function createProtection({store, secret, clock = Date.now, env = process.env}) {
  if (typeof secret !== 'string' || Buffer.byteLength(secret) < 32) {
    throw new Error('OTP_PROTECTION_UNAVAILABLE');
  }
  const settings = JSON.parse(env.OTP_PROTECTION_POLICY ?? '{}');
  if (!settings || Array.isArray(settings) || typeof settings !== 'object' ||
      Object.keys(settings).some((key) => !Object.hasOwn(limits, key))) {
    throw new Error('OTP_POLICY_UNAVAILABLE');
  }
  const cooldown = policyValue(settings, 'OTP_SEND_COOLDOWN_SECONDS') * 1000;
  const block = policyValue(settings, 'OTP_WRONG_BLOCK_SECONDS') * 1000;
  const wrongLimit = policyValue(settings, 'OTP_WRONG_LIMIT_15_MIN');
  const windows = [
    [15 * minute, policyValue(settings, 'OTP_SEND_LIMIT_15_MIN')],
    [60 * minute, policyValue(settings, 'OTP_SEND_LIMIT_HOUR')],
    [day, policyValue(settings, 'OTP_SEND_LIMIT_DAY')],
  ];
  const digest = (label, value) => createHmac('sha256', secret)
    .update(label).update('\0').update(value).digest('hex');

  function identity(event) {
    const attrs = event.request.userAttributes || {};
    const phone = normalizePhone(attrs.phone_number);
    if (event.request.userNotFound || !phone || typeof attrs.sub !== 'string' || !attrs.sub) return null;
    return {
      phone,
      key: 'PERSONAL_OTP#' + digest('destination', phone),
      subject: digest('identity', JSON.stringify([event.userPoolId, attrs.sub])),
    };
  }

  async function change(person, operation) {
    for (let attempt = 0; attempt < 8; attempt++) {
      const previous = await store.get(person.key);
      const now = clock();
      const state = {
        sends: (previous?.sends ?? []).filter((entry) => entry.at > now - day),
        wrong: (previous?.wrong ?? []).filter((at) => at > now - 15 * minute),
        blockedUntil: previous?.blockedUntil ?? 0,
      };
      const outcome = operation(state, now);
      if (!outcome.write) return outcome;
      const expiresAt = Math.ceil(Math.max(
        now, state.sends.at(-1)?.at + day || 0,
        state.wrong.at(-1) + 15 * minute || 0, state.blockedUntil,
      ) / 1000);
      if (await store.put(person.key, previous?.version, {...state, version: randomUUID(), expiresAt})) {
        return outcome;
      }
    }
    throw new Error('OTP_PROTECTION_UNAVAILABLE');
  }

  function reserve(person) {
    const id = randomUUID();
    return change(person, (state, now) => {
      let allowedAt = Math.max(state.blockedUntil, (state.sends.at(-1)?.at ?? -Infinity) + cooldown);
      for (const [span, maximum] of windows) {
        const recent = state.sends.filter(({at}) => at > now - span);
        if (recent.length >= maximum) allowedAt = Math.max(allowedAt, recent.at(-maximum).at + span);
      }
      if (allowedAt > now) return {allowedAt};
      state.sends.push({id, at: now, subject: person.subject});
      return {write: true, id, allowedAt: now + cooldown};
    });
  }

  function verify(person, id, matches) {
    return change(person, (state, now) => {
      const challenge = state.sends.find((row) => row.id === id && row.subject === person.subject);
      if (!challenge || challenge.consumed || challenge.at + challengeLifetime <= now) {
        return {accepted: false};
      }
      if (state.blockedUntil > now) return {accepted: false, blockedUntil: state.blockedUntil};
      if ((challenge.wrong ?? 0) >= 3) return {accepted: false};
      if (matches) {
        challenge.consumed = true;
        state.wrong = [];
        state.blockedUntil = 0;
      } else {
        challenge.wrong = (challenge.wrong ?? 0) + 1;
        state.wrong.push(now);
        if (state.wrong.length >= wrongLimit) state.blockedUntil = now + block;
      }
      return {write: true, accepted: matches, blockedUntil: state.blockedUntil};
    });
  }

  function code(person, id) {
    // Rejection sampling avoids modulo bias. The random challenge ID is single-use.
    for (let counter = 0; ; counter++) {
      const number = parseInt(digest('personal-otp-code', JSON.stringify([person.key, person.subject, id, counter])).slice(0, 8), 16);
      if (number < 4294000000) return String(number % 1_000_000).padStart(6, '0');
    }
  }

  return {identity, reserve, verify, code, cooldown};
}

module.exports = {asciiDigits, normalizePhone, createProtection};
