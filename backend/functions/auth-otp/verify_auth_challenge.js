'use strict';

const {timingSafeEqual} = require('node:crypto');
const {asciiDigits} = require('./otp-protection');
const {getProtection} = require('./otp-protection-store');
const {reviewAnswer} = require('./review-identity');

function createHandler({loadProtection = getProtection} = {}) {
  return async (event) => {
    event.response.answerCorrect = false;
    const protection = await loadProtection();
    const person = protection.identity(event);
    const id = event.request.privateChallengeParameters?.id;
    if (!person || typeof id !== 'string' || !/^[a-f0-9-]{36}$/.test(id)) return event;

    const answer = asciiDigits(event.request.challengeAnswer).trim();
    const reviewing = event.request.privateChallengeParameters.review === '1';
    const expected = reviewing ? reviewAnswer(event, process.env) : protection.code(person, id);
    if (expected == null) return event;
    const matches = /^\d{6}$/.test(answer) &&
      timingSafeEqual(Buffer.from(expected), Buffer.from(answer));
    const result = await protection.verify(person, id, matches);
    if (result.blockedUntil) throw new Error('OTP_TRY_LATER');
    event.response.answerCorrect = result.accepted;
    return event;
  };
}

module.exports = {handler: createHandler(), createHandler};
