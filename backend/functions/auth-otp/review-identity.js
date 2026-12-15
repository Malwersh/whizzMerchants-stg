'use strict';

const {normalizePhone} = require('./otp-protection');

// Leave the exception disabled in merchant pools. Only an explicitly wired,
// isolated review pool/client may use it.
function reviewAnswer(event, env = process.env) {
  const {REVIEW_ISOLATED_POOL_ID: pool, REVIEW_ISOLATED_CLIENT_ID: client,
    REVIEW_TEST_SUB: subject, REVIEW_TEST_PHONE: phone, REVIEW_TEST_CODE: code,
    MERCHANT_PERSONAL_POOL_ID: merchantPool} = env;
  if (env.REVIEW_OTP_ENABLED !== 'true' ||
      !/^[a-z]{2}(?:-[a-z]+)+-\d+_[A-Za-z0-9]+$/.test(pool ?? '') ||
      !/^[a-z]{2}(?:-[a-z]+)+-\d+_[A-Za-z0-9]+$/.test(merchantPool ?? '') ||
      !/^[a-z0-9]{10,128}$/i.test(client ?? '') ||
      !/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(subject ?? '') ||
      !normalizePhone(phone) || !/^\d{6}$/.test(code ?? '') ||
      pool === merchantPool || event.userPoolId !== pool ||
      event.callerContext?.clientId !== client || event.request.userNotFound) return null;
  const attrs = event.request.userAttributes;
  return attrs?.sub === subject && normalizePhone(attrs.phone_number) === normalizePhone(phone)
    ? code : null;
}

module.exports = {reviewAnswer};
