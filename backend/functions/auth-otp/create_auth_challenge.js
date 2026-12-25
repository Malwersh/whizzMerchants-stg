'use strict';

/**
 * Cognito CreateAuthChallenge trigger.
 * Generates a 6-digit code, sends it via OTPIQ, and keeps it in privateChallengeParameters
 * (server-side only, never returned to the client).
 * The same code is reused for retries within one sign-in session to avoid extra SMS cost.
 */
const {getProtection} = require('./otp-protection-store');
const {reviewAnswer} = require('./review-identity');
const { SSMClient, GetParameterCommand } = require('@aws-sdk/client-ssm');

const ssm = new SSMClient({});
const OTPIQ_URL = 'https://api.otpiq.com/api/sms';
const PROVIDER = process.env.OTPIQ_PROVIDER || 'whatsapp-telegram-sms';
const SENDER_ID = process.env.OTPIQ_SENDER_ID || '';

let cachedKey;

async function getApiKey() {
  if (cachedKey) return cachedKey;
  const res = await ssm.send(new GetParameterCommand({
    Name: process.env.OTPIQ_KEY_PARAM,
    WithDecryption: true,
  }));
  cachedKey = res.Parameter.Value;
  return cachedKey;
}

async function sendOtp(phoneE164, code, requestId) {
  const body = {
    phoneNumber: phoneE164.replace(/^\+/, ''), // OTPIQ expects digits only, e.g. 9647XXXXXXXXX
    smsType: 'verification',
    verificationCode: code,
    provider: PROVIDER,
  };
  if (SENDER_ID) body.senderId = SENDER_ID;

  const res = await fetch(OTPIQ_URL, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${await getApiKey()}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify(body),
  });

  if (!res.ok) {
    console.error('OTPIQ send failed', {status: res.status, requestId});
    throw new Error('Failed to send verification code');
  }
}

function createHandler({loadProtection = getProtection, deliver = sendOtp, clock = Date.now} = {}) {
  return async (event, context) => {
    const protection = await loadProtection();
    const person = protection.identity(event);
    const session = event.request.session || [];
    const last = session.at(-1);
    const prior = last?.challengeName === 'CUSTOM_CHALLENGE'
      ? /^OTP_V1:([a-f0-9-]{36}):(\d{10})$/.exec(last.challengeMetadata || '')
      : null;
    let id = prior?.[1];
    let resendAt = Number(prior?.[2] || 0);
    const review = person ? reviewAnswer(event, process.env) : null;
    if (person && !id) {
      // A fresh invocation without trusted session metadata cannot reuse a send
      // reservation. The conditional cooldown prevents duplicate delivery.
      const reservation = await protection.reserve(person);
      if (!reservation.id) throw new Error('OTP_TRY_LATER');
      id = reservation.id;
      resendAt = Math.ceil(reservation.allowedAt / 1000);
      if (!review) {
        try {
          await deliver(person.phone, protection.code(person, id), context?.awsRequestId);
        } catch (_) {
          throw new Error('OTP_DELIVERY_UNAVAILABLE');
        }
      }
    }

    if (!resendAt) resendAt = Math.ceil((clock() + protection.cooldown) / 1000);
    event.response.publicChallengeParameters = {resendAt: String(resendAt)};
    event.response.privateChallengeParameters = {id: id ?? '', ...(review ? {review: '1'} : {})};
    event.response.challengeMetadata = id ? `OTP_V1:${id}:${resendAt}` : 'OTP_V1:UNAVAILABLE';
    return event;
  };
}

module.exports = {handler: createHandler(), createHandler};
