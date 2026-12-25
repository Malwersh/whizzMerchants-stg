var __defProp = Object.defineProperty;
var __getOwnPropDesc = Object.getOwnPropertyDescriptor;
var __getOwnPropNames = Object.getOwnPropertyNames;
var __hasOwnProp = Object.prototype.hasOwnProperty;
var __export = (target, all) => {
  for (var name in all)
    __defProp(target, name, { get: all[name], enumerable: true });
};
var __copyProps = (to, from, except, desc) => {
  if (from && typeof from === "object" || typeof from === "function") {
    for (let key of __getOwnPropNames(from))
      if (!__hasOwnProp.call(to, key) && key !== except)
        __defProp(to, key, { get: () => from[key], enumerable: !(desc = __getOwnPropDesc(from, key)) || desc.enumerable });
  }
  return to;
};
var __toCommonJS = (mod) => __copyProps(__defProp({}, "__esModule", { value: true }), mod);

// <stdin>
var stdin_exports = {};
__export(stdin_exports, {
  buildDriverOffer: () => buildDriverOffer,
  buildFullCashOffer: () => buildFullCashOffer,
  decideDispatchTransition: () => decideDispatchTransition,
  dispatchValuesForOrder: () => dispatchValuesForOrder,
  dispatchWaveCount: () => dispatchWaveCount,
  dispatchWaveDuration: () => dispatchWaveDuration,
  dispatchWaveRule: () => dispatchWaveRule,
  pinnedFinancialWaveFence: () => pinnedFinancialWaveFence,
  prepareFullCashJournal: () => prepareFullCashJournal,
  prepareFullCashSettlement: () => prepareFullCashSettlement,
  validateDispatchPolicy: () => validateDispatchPolicy
});
module.exports = __toCommonJS(stdin_exports);

// backend/wallet-service/src/dispatchPolicy.ts
var invalid = () => {
  throw Object.assign(Error("INVALID_DISPATCH_POLICY"), { code: "INVALID_DISPATCH_POLICY", status: 400 });
};
function object(value, keys) {
  if (!value || typeof value !== "object" || Array.isArray(value) || Object.keys(value).sort().join(",") !== [...keys].sort().join(",")) return invalid();
  return value;
}
function integer(value, min, max) {
  if (!Number.isSafeInteger(value) || value < min || value > max) return invalid();
  return value;
}
function validateDispatchPolicy(value) {
  const root = object(value, ["schemaVersion", "performanceMode", "profiles"]);
  if (root.schemaVersion !== 2 || !["LEGACY_METRICS", "VERIFIED_SNAPSHOT_V1"].includes(root.performanceMode)) return invalid();
  const profiles = object(root.profiles, ["LEGACY", "FINANCIAL"]);
  for (const engine of ["LEGACY", "FINANCIAL"]) {
    const p = object(profiles[engine], ["normalWaves", "offerTtlSeconds", "waveDurationSeconds", "totalDispatchSeconds", "reassignmentWindowSeconds", "positionMaxAgeSeconds", "newDriverExemption", "repeatOffers", "recovery"]);
    if (!Array.isArray(p.normalWaves) || p.normalWaves.length < 1 || p.normalWaves.length > 10) return invalid();
    for (const [i, rule] of p.normalWaves.entries()) {
      const w = object(rule, ["number", "radiusMeters", "recipients", "minimumAcceptancePercent", "minimumCompletionPercent", "maximumConsecutiveDeclines"]);
      if (w.number !== i + 1) return invalid();
      integer(w.radiusMeters, 1, 5e4);
      if (w.recipients !== "ALL") integer(w.recipients, 1, 25);
      if (engine === "FINANCIAL" && w.recipients === "ALL") return invalid();
      integer(w.minimumAcceptancePercent, 0, 100);
      integer(w.minimumCompletionPercent, 0, 100);
      integer(w.maximumConsecutiveDeclines, 0, 999);
    }
    integer(p.offerTtlSeconds, 1, 900);
    integer(p.waveDurationSeconds, p.offerTtlSeconds, 900);
    integer(p.totalDispatchSeconds, 30, 3600);
    integer(p.reassignmentWindowSeconds, 30, 900);
    if (p.positionMaxAgeSeconds !== null) integer(p.positionMaxAgeSeconds, p.offerTtlSeconds, 900);
    if (engine === "FINANCIAL" && p.positionMaxAgeSeconds === null) return invalid();
    const exemption = object(p.newDriverExemption, ["belowCompletedTrips", "missingHistory"]);
    integer(exemption.belowCompletedTrips, 0, 100);
    if (!["LEGACY_COMPAT", "NOT_EXEMPT"].includes(exemption.missingHistory)) return invalid();
    const repeat = object(p.repeatOffers, ["reofferFromWave", "excludeUnassignedDrivers", "policy"]);
    if (repeat.reofferFromWave !== null) integer(repeat.reofferFromWave, 1, p.normalWaves.length);
    if (repeat.excludeUnassignedDrivers !== true || repeat.policy !== "LEGACY_COMPAT") return invalid();
    const recovery = object(p.recovery, ["enabled", "radiusMeters", "boostBasisPoints", "maximumPickupEtaSeconds", "durationSeconds", "budgetMinor", "legacyReference"]);
    if (typeof recovery.enabled !== "boolean") return invalid();
    if (recovery.enabled && (engine !== "FINANCIAL" || p.normalWaves.length !== 4 || recovery.radiusMeters === null || recovery.boostBasisPoints === null || recovery.boostBasisPoints === 0 || recovery.maximumPickupEtaSeconds === null || recovery.durationSeconds === null || recovery.budgetMinor === null || recovery.budgetMinor < 1e3)) return invalid();
    for (const [field, min, max] of [["radiusMeters", 1, 5e4], ["boostBasisPoints", 0, 1e4], ["maximumPickupEtaSeconds", 1, 7200], ["durationSeconds", 1, 1800], ["budgetMinor", 0, Number.MAX_SAFE_INTEGER]])
      if (recovery[field] !== null) integer(recovery[field], min, max);
    if (recovery.legacyReference !== null) {
      object(recovery.legacyReference, ["radiusMeters", "boostBasisPoints"]);
      integer(recovery.legacyReference.radiusMeters, 1, 5e4);
      integer(recovery.legacyReference.boostBasisPoints, 0, 1e4);
    }
  }
  if (Buffer.byteLength(JSON.stringify(root)) > 32e3) return invalid();
  return JSON.parse(JSON.stringify(root));
}
function dispatchWaveCount(profile) {
  return profile.normalWaves.length + Number(profile.recovery.enabled);
}
function dispatchWaveRecovery(profile, waveNumber) {
  if (!profile.recovery.enabled || waveNumber !== dispatchWaveCount(profile)) return null;
  const { boostBasisPoints, maximumPickupEtaSeconds, budgetMinor } = profile.recovery;
  return { boostBasisPoints, maximumPickupEtaSeconds, budgetMinor };
}
function dispatchWaveRule(profile, waveNumber) {
  if (!dispatchWaveRecovery(profile, waveNumber)) return profile.normalWaves[waveNumber - 1];
  return {
    number: waveNumber,
    radiusMeters: profile.recovery.radiusMeters,
    recipients: profile.normalWaves[profile.normalWaves.length - 1].recipients,
    minimumAcceptancePercent: 0,
    minimumCompletionPercent: 0,
    maximumConsecutiveDeclines: 999
  };
}
function dispatchWaveDuration(profile, waveNumber) {
  return dispatchWaveRecovery(profile, waveNumber) ? profile.recovery.durationSeconds : profile.waveDurationSeconds;
}

// backend/wallet-service/src/deliveryOperationsPolicy.ts
var OPERATIONS_LIMITS = { quoteMaxPerCustomerPerMinute: [1, 120], driverOfferTtlSeconds: [1, 900], driverPositionMaxAgeSeconds: [1, 900], reassignmentWindowSeconds: [30, 900], maximumWaves: [1, 10] };
function validateOperationsValues(input) {
  const bad2 = (code = "INVALID_DISPATCH_SETTINGS") => {
    throw Object.assign(Error(code), { code, status: 400 });
  };
  if (!input || typeof input !== "object" || Array.isArray(input) || Object.keys(input).filter((k) => k !== "dispatch").sort().join(",") !== Object.keys(OPERATIONS_LIMITS).sort().join(",")) return bad2();
  const v = input;
  for (const k of Object.keys(OPERATIONS_LIMITS)) {
    const [min, max] = OPERATIONS_LIMITS[k];
    if (!Number.isSafeInteger(v[k]) || v[k] < min || v[k] > max) return bad2();
  }
  if (v.driverPositionMaxAgeSeconds < v.driverOfferTtlSeconds) return bad2("POSITION_WINDOW_TOO_SHORT");
  if (Object.prototype.hasOwnProperty.call(v, "dispatch")) {
    const dispatch = validateDispatchPolicy(v.dispatch), p = dispatch.profiles.FINANCIAL;
    if (p.offerTtlSeconds !== v.driverOfferTtlSeconds || p.positionMaxAgeSeconds !== v.driverPositionMaxAgeSeconds || p.reassignmentWindowSeconds !== v.reassignmentWindowSeconds || p.normalWaves.length !== v.maximumWaves) return bad2("DISPATCH_LIMITS_CONFLICT");
    return { ...v, dispatch };
  }
  return { ...v };
}
function validateOperationsSnapshot(input) {
  if (!input || typeof input !== "object" || Array.isArray(input) || Object.keys(input).sort().join(",") !== "values,version" || !Number.isSafeInteger(input.version) || input.version < 0) throw Error("DELIVERY_OPERATIONS_UNAVAILABLE");
  return { version: input.version, values: validateOperationsValues(input.values) };
}
function dispatchValuesForOrder(values, supportsRecovery) {
  const dispatch = values.dispatch;
  if (!dispatch || supportsRecovery || !dispatch.profiles.FINANCIAL.recovery.enabled) return values;
  const financial = dispatch.profiles.FINANCIAL;
  return { ...values, dispatch: { ...dispatch, profiles: {
    ...dispatch.profiles,
    FINANCIAL: { ...financial, recovery: { ...financial.recovery, enabled: false } }
  } } };
}

// backend/wallet-service/src/deliveryQuoteRecord.ts
var import_node_crypto = require("node:crypto");

// backend/wallet-service/src/money.ts
var MoneyError = class extends Error {
  constructor(code) {
    super(code);
    this.code = code;
    this.name = "MoneyError";
  }
};
var MAX = BigInt(Number.MAX_SAFE_INTEGER);
function integer2(value) {
  if (typeof value !== "number" || !Number.isSafeInteger(value)) throw new MoneyError("INVALID_MONEY");
  return value;
}
function bounded(value) {
  if (value > MAX || value < -MAX) throw new MoneyError("MONEY_OVERFLOW");
  return Number(value);
}
function moneyFromMinor(minorAmount) {
  return Object.freeze({ currency: "IQD", scale: 1e3, moneySchemaVersion: 1, minorAmount: integer2(minorAmount) === 0 ? 0 : minorAmount });
}
function readMoney(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new MoneyError("INVALID_MONEY");
  const row3 = value;
  if (row3.currency !== "IQD" || row3.scale !== 1e3 || row3.moneySchemaVersion !== 1) throw new MoneyError("UNSUPPORTED_MONEY_SCHEMA");
  if (Object.keys(row3).some((key) => !["currency", "scale", "moneySchemaVersion", "minorAmount"].includes(key))) throw new MoneyError("INVALID_MONEY");
  return moneyFromMinor(integer2(row3.minorAmount));
}
function fromWholeIqd(amount3) {
  return moneyFromMinor(bounded(BigInt(integer2(amount3)) * 1000n));
}
function toWholeIqdExact(value) {
  const amount3 = readMoney(value).minorAmount;
  if (amount3 % 1e3 !== 0) throw new MoneyError("PRECISION_LOSS");
  return amount3 / 1e3;
}
function addMoney(...values) {
  return moneyFromMinor(bounded(values.reduce((sum, value) => sum + BigInt(readMoney(value).minorAmount), 0n)));
}
function subtractMoney(left, right) {
  return moneyFromMinor(bounded(BigInt(readMoney(left).minorAmount) - BigInt(readMoney(right).minorAmount)));
}
function readWholeIqdRounding(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new MoneyError("INVALID_ROUNDING");
  const r = value;
  if (Object.keys(r).sort().join(",") !== "incrementIqd,mode" || typeof r.incrementIqd !== "number" || !Number.isSafeInteger(r.incrementIqd) || r.incrementIqd < 1 || r.incrementIqd > Math.floor(Number.MAX_SAFE_INTEGER / 1e3) || !["EXACT", "TOWARD_ZERO", "HALF_AWAY_FROM_ZERO", "CEILING"].includes(r.mode)) throw new MoneyError("INVALID_ROUNDING");
  return Object.freeze({ incrementIqd: r.incrementIqd, mode: r.mode });
}
function quantizeWholeIqd(value, policy) {
  const p = readWholeIqdRounding(policy), amount3 = BigInt(readMoney(value).minorAmount), step = BigInt(p.incrementIqd) * 1000n;
  let units = amount3 / step;
  const remainder = amount3 % step;
  if (remainder !== 0n) {
    if (p.mode === "EXACT") throw new MoneyError("PRECISION_LOSS");
    if (p.mode === "CEILING" && remainder > 0n) units += 1n;
    const absolute = remainder < 0n ? -remainder : remainder;
    if (p.mode === "HALF_AWAY_FROM_ZERO" && absolute * 2n >= step) units += amount3 < 0n ? -1n : 1n;
  }
  return moneyFromMinor(bounded(units * step));
}
function multiplyMoney(value, numerator, denominator, rounding) {
  const amount3 = BigInt(readMoney(value).minorAmount);
  if (integer2(numerator) < 0 || integer2(denominator) <= 0) throw new MoneyError("INVALID_MONEY");
  if (!["EXACT", "TOWARD_ZERO", "HALF_AWAY_FROM_ZERO"].includes(rounding)) throw new MoneyError("INVALID_ROUNDING");
  const product = amount3 * BigInt(numerator), divisor = BigInt(denominator);
  let quotient = product / divisor;
  const remainder = product % divisor;
  if (remainder !== 0n) {
    if (rounding === "EXACT") throw new MoneyError("PRECISION_LOSS");
    const absolute = remainder < 0n ? -remainder : remainder;
    if (rounding === "HALF_AWAY_FROM_ZERO" && absolute * 2n >= divisor) quotient += product < 0n ? -1n : 1n;
  }
  return moneyFromMinor(bounded(quotient));
}

// backend/wallet-service/src/walletBindings.ts
var defaults = {
  WALLETS: ["WALLETS_TABLE", "dev-Wallets"],
  LEDGER: ["LEDGER_TABLE", "dev-LedgerEntries"],
  HOLDS: ["HOLDS_TABLE", "dev-Holds"],
  TOPUP_REQUESTS: ["TOPUP_REQUESTS_TABLE", "dev-TopupRequests"],
  AUDIT_LOG: ["AUDIT_LOG_TABLE", "dev-AuditLog"],
  IDEMPOTENCY_KEYS: ["IDEMPOTENCY_KEYS_TABLE", "dev-IdempotencyKeys"]
};
function walletBindings(env = process.env) {
  const stages = [env.ENVIRONMENT, env.PLATFORM_ENVIRONMENT].filter(Boolean);
  const production = stages.some((stage) => stage === "production" || stage === "prod");
  const invalid2 = (field) => {
    throw new Error("WALLET_BINDING_NOT_CONFIGURED: " + field);
  };
  if (production && stages.some((stage) => stage !== "production" && stage !== "prod")) {
    invalid2("ENVIRONMENT_CONFLICT");
  }
  if (production && env.AWS_REGION !== "us-east-1") invalid2("AWS_REGION");
  const tables = {};
  for (const key of Object.keys(defaults)) {
    const [variable, fallback] = defaults[key];
    const value = env[variable] || fallback;
    if (production && !/^wizz-production-[A-Za-z0-9_-]+$/.test(value)) invalid2(variable);
    tables[key] = value;
  }
  if (production && new Set(Object.values(tables)).size !== Object.keys(tables).length) {
    invalid2("DISTINCT_FINANCIAL_TABLES");
  }
  return { tables, region: env.AWS_REGION || "me-south-1" };
}
function walletOrderTable(env = process.env) {
  const bindings = walletBindings(env);
  const production = [env.ENVIRONMENT, env.PLATFORM_ENVIRONMENT].some((v) => v === "production" || v === "prod");
  const table = env.ORDERS_TABLE || "WizzOrders";
  if (production && (!/^wizz-production-[A-Za-z0-9_-]+$/.test(table) || Object.values(bindings.tables).includes(table))) {
    throw new Error("WALLET_BINDING_NOT_CONFIGURED: ORDERS_TABLE");
  }
  return table;
}
function walletLifecycleTable(env = process.env) {
  const bindings = walletBindings(env);
  const production = [env.ENVIRONMENT, env.PLATFORM_ENVIRONMENT].some((v) => v === "production" || v === "prod");
  const table = env.WALLET_LIFECYCLE_TABLE;
  if (production && (!table || !/^wizz-production-[A-Za-z0-9_-]+$/.test(table) || Object.values(bindings.tables).includes(table) || table === env.ORDERS_TABLE)) {
    throw new Error("WALLET_BINDING_NOT_CONFIGURED: WALLET_LIFECYCLE_TABLE");
  }
  return table;
}
function isFinancialOrderProduction(env) {
  const stages = [env.ENVIRONMENT, env.PLATFORM_ENVIRONMENT, env.STAGE].filter(Boolean);
  const production = stages.some((stage) => stage === "production" || stage === "prod");
  if (production && stages.some((stage) => stage !== "production" && stage !== "prod")) {
    throw new Error("WALLET_BINDING_NOT_CONFIGURED: ENVIRONMENT_CONFLICT");
  }
  return production;
}
function financialOrderTables(env = process.env) {
  if (!isFinancialOrderProduction(env)) {
    return {
      orders: "WizzOrders",
      wallets: "staging-Wallets",
      holds: "staging-Holds",
      ledger: "staging-LedgerEntries",
      audit: "staging-AuditLog",
      lifecycle: "staging-WalletLifecycle",
      staff: "staging-PlatformStaff",
      offerJourney: "staging-WizzOfferJourney"
    };
  }
  const production = { ...env, ENVIRONMENT: "production" };
  const { tables } = walletBindings(production);
  const orders = walletOrderTable(production);
  const lifecycle = walletLifecycleTable(production);
  const staff = env.STAFF_TABLE ?? "";
  const offerJourney = env.OFFER_JOURNEY_TABLE ?? "";
  for (const [field, table] of [["STAFF_TABLE", staff], ["OFFER_JOURNEY_TABLE", offerJourney]]) {
    if (!/^wizz-production-[A-Za-z0-9_-]+$/.test(table)) {
      throw new Error("WALLET_BINDING_NOT_CONFIGURED: " + field);
    }
  }
  const names = [...Object.values(tables), orders, lifecycle, staff, offerJourney];
  if (new Set(names).size !== names.length) {
    throw new Error("WALLET_BINDING_NOT_CONFIGURED: DISTINCT_ORDER_FINANCIAL_TABLES");
  }
  return {
    orders,
    lifecycle,
    staff,
    offerJourney,
    wallets: tables.WALLETS,
    holds: tables.HOLDS,
    ledger: tables.LEDGER,
    audit: tables.AUDIT_LOG
  };
}
function financialDispatchTables(env = process.env) {
  const tables = financialOrderTables(env);
  const defaults2 = {
    jobs: ["DISPATCH_JOBS_TABLE", "WizzDispatchJobs_staging"],
    live: ["DRIVER_LIVE_STATE_TABLE", "WizzDriverLiveState_staging"],
    offers: ["WAVE_OFFERS_TABLE", "WaveOffers_staging"],
    quotes: ["DELIVERY_QUOTES_TABLE", "staging-DeliveryQuotes"],
    driver: ["DRIVERS_TABLE", "WhizzDrivers_staging"],
    branch: ["MERCHANTS_TABLE", "WhizzMerchants_Businesses"],
    deletion: ["ACCOUNT_DELETION_TABLE", "staging-AccountDeletion"]
  };
  const production = isFinancialOrderProduction(env);
  const dispatch = {};
  for (const key of Object.keys(defaults2)) {
    const [variable, fallback] = defaults2[key];
    const value = production ? env[variable] || "" : fallback;
    if (production && !/^wizz-production-[A-Za-z0-9_-]+$/.test(value)) {
      throw new Error("WALLET_BINDING_NOT_CONFIGURED: " + variable);
    }
    dispatch[key] = value;
  }
  const names = [...Object.values(tables), ...Object.values(dispatch), env.TOPUP_REQUESTS_TABLE, env.IDEMPOTENCY_KEYS_TABLE];
  if (production && new Set(names).size !== names.length) {
    throw new Error("WALLET_BINDING_NOT_CONFIGURED: DISTINCT_DISPATCH_TABLES");
  }
  return { ...tables, ...dispatch };
}

// backend/wallet-service/src/deliveryQuoteRecord.ts
var quoteEntityIdValid = (v) => typeof v === "string" && /^[A-Za-z0-9_.:-]{1,150}$/.test(v);
function quoteCanonical(v) {
  return Array.isArray(v) ? "[" + v.map(quoteCanonical).join(",") + "]" : v && typeof v === "object" ? "{" + Object.keys(v).sort().map((k) => JSON.stringify(k) + ":" + quoteCanonical(v[k])).join(",") + "}" : JSON.stringify(v);
}
var quoteHash = (v) => (0, import_node_crypto.createHash)("sha256").update(quoteCanonical(v)).digest("hex");

// backend/wallet-service/src/driverFinancialTransaction.ts
var import_lib_dynamodb = require("@aws-sdk/lib-dynamodb");
var detach = (v) => JSON.parse(JSON.stringify(v));
var equal = (a, b) => quoteCanonical(a) === quoteCanonical(b);
async function strongGet(db, TableName, Key) {
  return structuredClone((await db.send(new import_lib_dynamodb.GetCommand({ TableName, Key, ConsistentRead: true }))).Item ?? null);
}
function exactCheck(TableName, Key, saved, fields2 = Object.keys(saved)) {
  const names = {}, values = {}, conditions = [];
  fields2.forEach((field, i) => {
    names["#f" + i] = field;
    if (saved[field] === void 0) conditions.push(`attribute_not_exists(#f${i})`);
    else {
      values[":v" + i] = structuredClone(saved[field]);
      conditions.push(`#f${i}=:v${i}`);
    }
  });
  return { ConditionCheck: {
    TableName,
    Key,
    ConditionExpression: conditions.join(" AND "),
    ExpressionAttributeNames: names,
    ...Object.keys(values).length ? { ExpressionAttributeValues: values } : {}
  } };
}

// backend/wallet-service/src/dispatchCycle.ts
var bad = () => {
  throw Object.assign(Error("DISPATCH_CYCLE_CONFLICT"), { code: "DISPATCH_CYCLE_CONFLICT" });
};
var date = (value) => {
  if (typeof value !== "string" || !Number.isFinite(Date.parse(value)) || new Date(Date.parse(value)).toISOString() !== value) return bad();
  return Date.parse(value);
};
function createDispatchCycle(input) {
  if (!input || Object.keys(input).filter((k) => k !== "keyVersion").sort().join(",") !== "assignmentId,engine,id,orderId,policy,startedAt" || Object.prototype.hasOwnProperty.call(input, "keyVersion") && ![2, 3].includes(input.keyVersion) || input.keyVersion === 3 && input.engine !== "FINANCIAL" || ![input.id, input.orderId, input.assignmentId].every(quoteEntityIdValid) || !["LEGACY", "FINANCIAL"].includes(input.engine)) return bad();
  const snapshot = validateOperationsSnapshot(input.policy);
  if (snapshot.version < 1 || !snapshot.values.dispatch) return bad();
  const dispatch = validateDispatchPolicy(snapshot.values.dispatch), profile = dispatch.profiles[input.engine], start = date(input.startedAt);
  const deadline = start + profile.totalDispatchSeconds * 1e3;
  if (!Number.isSafeInteger(deadline)) return bad();
  const body = { schemaVersion: 1, ...input.keyVersion !== void 0 ? { keyVersion: input.keyVersion } : {}, id: input.id, orderId: input.orderId, assignmentId: input.assignmentId, engine: input.engine, startedAt: input.startedAt, searchDeadline: new Date(deadline).toISOString(), policy: snapshot };
  return { ...detach(body), digest: quoteHash(body) };
}
function validateDispatchCycle(value) {
  if (!value || typeof value !== "object" || Array.isArray(value) || Object.keys(value).filter((k) => k !== "keyVersion").sort().join(",") !== "assignmentId,digest,engine,id,orderId,policy,schemaVersion,searchDeadline,startedAt" || Object.prototype.hasOwnProperty.call(value, "keyVersion") && ![2, 3].includes(value.keyVersion) || value.schemaVersion !== 1) return bad();
  const rebuilt = createDispatchCycle({ id: value.id, orderId: value.orderId, assignmentId: value.assignmentId, engine: value.engine, startedAt: value.startedAt, policy: value.policy, ...value.keyVersion !== void 0 ? { keyVersion: value.keyVersion } : {} });
  if (rebuilt.digest !== value.digest || rebuilt.searchDeadline !== value.searchDeadline) return bad();
  return rebuilt;
}
function decideDispatchTransition(value, progress, at) {
  const c = validateDispatchCycle(value), now = date(at), p = c.policy.values.dispatch.profiles[c.engine];
  if (!progress || Object.keys(progress).sort().join(",") !== "assigned,currentWave,terminal,waveDeadline,waveState" || !Number.isSafeInteger(progress.currentWave) || progress.currentWave < 0 || progress.currentWave > dispatchWaveCount(p) || typeof progress.assigned !== "boolean" || typeof progress.terminal !== "boolean" || !["NONE", "PREPARING", "OPEN", "EXPIRED", "EMPTY", "ALL_DECLINED"].includes(progress.waveState)) return bad();
  if (progress.waveDeadline !== null) date(progress.waveDeadline);
  if (progress.assigned) return { action: "STOP", reason: "ASSIGNED" };
  if (progress.terminal) return { action: "STOP", reason: "ORDER_TERMINAL" };
  if (now < date(c.startedAt)) return bad();
  if (now >= date(c.searchDeadline)) return { action: "REVIEW", reason: "SEARCH_DEADLINE" };
  if (progress.currentWave === 0) {
    if (progress.waveState !== "NONE" || progress.waveDeadline !== null) return bad();
  } else {
    if (progress.waveState === "NONE" || progress.waveDeadline === null || date(progress.waveDeadline) < date(c.startedAt) || date(progress.waveDeadline) > date(c.searchDeadline)) return bad();
    if (progress.waveState === "PREPARING") return date(progress.waveDeadline) > now ? { action: "RESUME", waveNumber: progress.currentWave } : { action: "REVIEW", reason: "PREPARATION_DEADLINE" };
    if (progress.waveState === "OPEN" && date(progress.waveDeadline) > now) return { action: "WAIT", until: progress.waveDeadline };
    if (progress.waveState === "EXPIRED" && date(progress.waveDeadline) > now) return bad();
  }
  if (progress.currentWave >= dispatchWaveCount(p)) return { action: "REVIEW", reason: p.recovery.enabled ? "RECOVERY_WAVE_EXHAUSTED" : "NORMAL_WAVES_EXHAUSTED" };
  const number = progress.currentWave + 1, deadline = Math.min(now + dispatchWaveDuration(p, number) * 1e3, date(c.searchDeadline));
  return { action: "START_WAVE", waveNumber: number, rule: detach(dispatchWaveRule(p, number)), deadline: new Date(deadline).toISOString(), offerTtlSeconds: p.offerTtlSeconds, remainingSeconds: Math.floor((date(c.searchDeadline) - now) / 1e3) };
}

// backend/wallet-service/src/dispatchWaveFence.ts
async function pinnedFinancialWaveFence(db, assignment, offer, waveNumber, wave, at) {
  if (!Object.prototype.hasOwnProperty.call(assignment, "dispatchCycle")) return [];
  const fail8 = () => {
    throw Error("PINNED_WAVE_NOT_READY");
  }, c = validateDispatchCycle(assignment.dispatchCycle), ref = assignment.dispatchTransition;
  if (c.engine !== "FINANCIAL" || c.assignmentId !== offer.assignmentId || c.orderId !== offer.orderId || !ref || ref.cycleId !== c.id || !Number.isSafeInteger(ref.sequence) || typeof ref.id !== "string") return fail8();
  const profile = c.policy.values.dispatch.profiles.FINANCIAL;
  const validDate = (v) => typeof v === "string" && Number.isFinite(Date.parse(v)) && new Date(Date.parse(v)).toISOString() === v;
  const recovery = dispatchWaveRecovery(profile, waveNumber);
  if (!equal(offer.source?.dispatchRecovery ?? null, recovery)) return fail8();
  const jobs = financialDispatchTables().jobs;
  const key = { orderId: c.orderId, SK: "DISPATCH_TRANSITION#" + ref.id }, intent = await strongGet(db, jobs, key);
  if (!intent || intent.kind !== "DISPATCH_TRANSITION" || intent.action !== "START_WAVE" || intent.state !== "APPLIED" || intent.intentId !== ref.id || intent.sequence !== ref.sequence || intent.cycleId !== c.id || intent.cycleDigest !== c.digest || intent.assignmentId !== c.assignmentId || intent.policyVersion !== c.policy.version || intent.waveNumber !== waveNumber || !equal(intent.rule, dispatchWaveRule(profile, waveNumber)) || intent.offerTtlSeconds !== profile.offerTtlSeconds || !validDate(intent.createdAt) || !validDate(intent.appliedAt) || !validDate(intent.waveDeadline) || !validDate(offer.expiresAt) || Date.parse(intent.waveDeadline) > Math.min(Date.parse(c.searchDeadline), Date.parse(intent.createdAt) + dispatchWaveDuration(profile, waveNumber) * 1e3) || Date.parse(intent.waveDeadline) <= at || Date.parse(c.searchDeadline) <= at || Date.parse(offer.expiresAt) > Date.parse(intent.waveDeadline) || !wave || wave.kind !== "FINANCIAL_WAVE" || wave.state !== "READY" || wave.waveNumber !== waveNumber || wave.cycleDigest !== c.digest || wave.transitionId !== intent.intentId || wave.assignmentId !== c.assignmentId || !wave.driverIds?.includes(offer.driverId)) return fail8();
  return [exactCheck(jobs, key, intent)];
}

// backend/wallet-service/src/deliveryPricing.ts
var PricingError = class extends Error {
  constructor(code) {
    super(code);
    this.code = code;
    this.name = "PricingError";
  }
};
function fail() {
  throw new PricingError("INVALID_PRICING");
}
function row(value, keys) {
  if (!value || typeof value !== "object" || Array.isArray(value)) return fail();
  const r = value;
  if (Object.keys(r).some((k) => !keys.includes(k)) || keys.some((k) => !Object.prototype.hasOwnProperty.call(r, k))) return fail();
  return r;
}
function ruleRow(value, keys) {
  return row(value, [...keys, ...value && typeof value === "object" && Object.prototype.hasOwnProperty.call(value, "finalRounding") ? ["finalRounding"] : []]);
}
function roundingPolicy(r) {
  if (!Object.prototype.hasOwnProperty.call(r, "finalRounding")) return void 0;
  try {
    return readWholeIqdRounding(r.finalRounding);
  } catch {
    return fail();
  }
}
function roundingLimits(policy, minimum2, maximum) {
  if (policy && [minimum2, maximum].some((m) => BigInt(m.minorAmount) % (BigInt(policy.incrementIqd) * 1000n) !== 0n)) return fail();
}
function text(value) {
  if (typeof value !== "string" || !/^[A-Za-z0-9_.:-]{1,150}$/.test(value)) return fail();
  return value;
}
function integer3(value, min = 0) {
  if (typeof value !== "number" || !Number.isSafeInteger(value) || value < min) return fail();
  return value;
}
function amount(value) {
  const m = readMoney(value);
  if (m.minorAmount < 0) return fail();
  return m;
}
function timestamp(value) {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(value)) return fail();
  const ms = Date.parse(value);
  if (!Number.isFinite(ms) || new Date(ms).toISOString() !== value) return fail();
  return ms;
}
var zero = moneyFromMinor(0);
var scopeTypes = ["GLOBAL", "GOVERNORATE", "CITY", "ZONE", "MERCHANT", "BRANCH"];
function scope(value) {
  const s = row(value, ["type", "id"]);
  if (!scopeTypes.includes(s.type)) return fail();
  const id2 = text(s.id);
  if (s.type === "GLOBAL" && id2 !== "GLOBAL") return fail();
  return { type: s.type, id: id2 };
}
function context(value) {
  const c = row(value, ["branchId", "merchantId", "zoneId", "cityId", "governorateId", "vehicleType"]);
  return { branchId: text(c.branchId), merchantId: text(c.merchantId), zoneId: text(c.zoneId), cityId: text(c.cityId), governorateId: text(c.governorateId), vehicleType: text(c.vehicleType) };
}
function common(r) {
  const version = integer3(r.version, 1), s = scope(r.scope), priority = integer3(r.priority);
  if (!["DRAFT", "PUBLISHED", "ARCHIVED"].includes(r.status)) return fail();
  const start = timestamp(r.effectiveFrom), end = r.effectiveTo === null ? Infinity : timestamp(r.effectiveTo);
  if (end <= start) return fail();
  const rounding = r.rounding;
  if (!["EXACT", "TOWARD_ZERO", "HALF_AWAY_FROM_ZERO"].includes(rounding)) return fail();
  if (r.vehicleType !== null) text(r.vehicleType);
  return { id: text(r.id), version, scope: s, priority, status: r.status, start, end, rounding, vehicleType: r.vehicleType, finalRounding: roundingPolicy(r) };
}
var commonKeys = ["id", "version", "scope", "priority", "status", "effectiveFrom", "effectiveTo", "rounding", "vehicleType"];
function surcharge(value) {
  const s = row(value, ["afterMeters", "flat", "perKm"]);
  return { afterMeters: integer3(s.afterMeters), flat: amount(s.flat), perKm: amount(s.perKm) };
}
function peaks(value) {
  if (!Array.isArray(value) || value.length > 100) return fail();
  const list = value.map((v) => {
    const p = row(v, ["id", "from", "to", "amount"]);
    const start = timestamp(p.from), end = timestamp(p.to);
    if (end <= start) return fail();
    return { id: text(p.id), start, end, amount: amount(p.amount) };
  }).sort((a, b) => a.start - b.start);
  if (new Set(list.map((p) => p.id)).size !== list.length || list.some((p, i) => i > 0 && p.start < list[i - 1].end)) return fail();
  return list;
}
function compensationRule(value) {
  const r = ruleRow(value, [...commonKeys, "base", "pickupPerKm", "pickupIncludedMeters", "deliveryPerKm", "perMinute", "longDistance", "peaks", "minimum", "maximum", "fallbackPolicyId"]);
  const c = common(r), minimum2 = amount(r.minimum), maximum = amount(r.maximum);
  if (maximum.minorAmount < minimum2.minorAmount) return fail();
  roundingLimits(c.finalRounding, minimum2, maximum);
  if (r.fallbackPolicyId !== null) text(r.fallbackPolicyId);
  return {
    ...c,
    base: amount(r.base),
    pickupPerKm: amount(r.pickupPerKm),
    pickupIncludedMeters: integer3(r.pickupIncludedMeters),
    deliveryPerKm: amount(r.deliveryPerKm),
    perMinute: amount(r.perMinute),
    longDistance: surcharge(r.longDistance),
    peaks: peaks(r.peaks),
    minimum: minimum2,
    maximum,
    fallbackPolicyId: r.fallbackPolicyId
  };
}
function select(rules, c, at) {
  const ids = { GLOBAL: "GLOBAL", GOVERNORATE: c.governorateId, CITY: c.cityId, ZONE: c.zoneId, MERCHANT: c.merchantId, BRANCH: c.branchId };
  const matches = rules.filter((r) => r.status === "PUBLISHED" && r.start <= at && at < r.end && ids[r.scope.type] === r.scope.id && (r.vehicleType === null || r.vehicleType === c.vehicleType));
  matches.sort((a, b) => scopeTypes.indexOf(b.scope.type) - scopeTypes.indexOf(a.scope.type) || b.priority - a.priority);
  if (!matches.length) throw new PricingError("NO_PRICING_RULE");
  if (matches[1] && matches[0].scope.type === matches[1].scope.type && matches[0].priority === matches[1].priority) throw new PricingError("AMBIGUOUS_PRICING_RULE");
  return matches[0];
}
function readRules(values, parse) {
  if (!Array.isArray(values) || values.length > 1e3) return fail();
  const rules = values.map(parse);
  const identities = values.map((v) => `${v.id}:${v.version}`);
  if (new Set(identities).size !== identities.length) return fail();
  return rules;
}
function route(value, at, fallbackPolicyId) {
  const r = row(value, ["id", "source", "quality", "fallbackPolicyId", "distanceMeters", "durationSeconds", "measuredAt", "expiresAt"]);
  const measuredAt = timestamp(r.measuredAt), expiresAt = timestamp(r.expiresAt);
  text(r.id);
  text(r.source);
  if (measuredAt > at || expiresAt <= at || expiresAt <= measuredAt) throw new PricingError("ROUTE_UNAVAILABLE");
  if (r.quality !== "ROAD" && r.quality !== "ESTIMATED") return fail();
  if (r.quality === "ROAD" && r.fallbackPolicyId !== null) return fail();
  if (r.quality === "ESTIMATED" && (fallbackPolicyId === null || text(r.fallbackPolicyId) !== fallbackPolicyId)) throw new PricingError("ROUTE_UNAVAILABLE");
  return Object.freeze({
    id: r.id,
    source: r.source,
    quality: r.quality,
    fallbackPolicyId: r.fallbackPolicyId,
    distanceMeters: integer3(r.distanceMeters),
    durationSeconds: integer3(r.durationSeconds),
    measuredAt: r.measuredAt,
    expiresAt: r.expiresAt
  });
}
function scaled(m, count, units, rounding) {
  return multiplyMoney(m, count, units, rounding);
}
function longPay(s, meters, rounding) {
  return meters > s.afterMeters ? addMoney(s.flat, scaled(s.perKm, meters - s.afterMeters, 1e3, rounding)) : zero;
}
function peakPay(list, at) {
  return list.find((p) => p.start <= at && at < p.end)?.amount ?? zero;
}
function clamp(m, min, max) {
  return m.minorAmount < min.minorAmount ? min : m.minorAmount > max.minorAmount ? max : m;
}
function reference(r) {
  return Object.freeze({ id: r.id, version: r.version, scope: Object.freeze({ ...r.scope }) });
}
function calculateDriverEarning(value) {
  const input = row(value, ["schemaVersion", "at", "context", "rules", "pickupRoute", "deliveryRoute"]);
  if (input.schemaVersion !== 1) return fail();
  const at = timestamp(input.at), c = context(input.context), r = select(readRules(input.rules, compensationRule), c, at);
  const pickupRoute = route(input.pickupRoute, at, r.fallbackPolicyId), deliveryRoute = route(input.deliveryRoute, at, r.fallbackPolicyId);
  const pickup = scaled(r.pickupPerKm, Math.max(0, pickupRoute.distanceMeters - r.pickupIncludedMeters), 1e3, r.rounding);
  const delivery = scaled(r.deliveryPerKm, deliveryRoute.distanceMeters, 1e3, r.rounding);
  const seconds = BigInt(pickupRoute.durationSeconds) + BigInt(deliveryRoute.durationSeconds);
  const meters = BigInt(pickupRoute.distanceMeters) + BigInt(deliveryRoute.distanceMeters);
  if (seconds > BigInt(Number.MAX_SAFE_INTEGER) || meters > BigInt(Number.MAX_SAFE_INTEGER)) return fail();
  const time2 = scaled(r.perMinute, Number(seconds), 60, r.rounding);
  const longDistance = longPay(r.longDistance, deliveryRoute.distanceMeters, r.rounding), peak = peakPay(r.peaks, at);
  const beforeLimits = addMoney(r.base, pickup, delivery, time2, longDistance, peak);
  const boundedEarning = clamp(beforeLimits, r.minimum, r.maximum);
  const driverEarning = r.finalRounding ? quantizeWholeIqd(boundedEarning, r.finalRounding) : boundedEarning;
  return Object.freeze({
    engineVersion: "DRIVER_COMPENSATION_V1",
    basis: "CALCULATION_PROPOSAL",
    rule: reference(r),
    pickupRoute,
    deliveryRoute,
    totalDistanceMeters: Number(meters),
    totalDurationSeconds: Number(seconds),
    components: Object.freeze({ base: r.base, pickup, delivery, time: time2, longDistance, peak, beforeLimits, limitAdjustment: subtractMoney(boundedEarning, beforeLimits), ...r.finalRounding ? { finalRounding: r.finalRounding, finalRoundingAdjustment: subtractMoney(driverEarning, boundedEarning) } : {} }),
    driverEarning
  });
}

// backend/wallet-service/src/orderAllocation.ts
var AllocationError = class extends Error {
  constructor(code) {
    super(code);
    this.code = code;
    this.name = "AllocationError";
  }
};
var fields = ["goodsGross", "merchantGoodsDiscount", "platformGoodsDiscount", "merchantCommission", "serviceFee", "customerDeliveryFee", "driverEarning", "driverTip", "merchantOtherCharges", "platformOtherCharges", "thirdPartyOtherCharges"];
function allocateOrder(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new AllocationError("INVALID_ALLOCATION");
  const raw = value;
  if (raw.allocationSchemaVersion !== 1 || !["COD", "PREPAID"].includes(raw.paymentMethod) || Object.keys(raw).some((key) => !["allocationSchemaVersion", "paymentMethod", ...fields].includes(key))) throw new AllocationError("INVALID_ALLOCATION");
  const amounts = {};
  for (const field of fields) {
    amounts[field] = readMoney(raw[field]);
    if (amounts[field].minorAmount < 0) throw new AllocationError("NEGATIVE_COMPONENT");
  }
  const a = amounts, zero2 = moneyFromMinor(0);
  const merchantGoodsEntitlement = subtractMoney(a.goodsGross, a.merchantGoodsDiscount);
  const customerGoodsPayment = subtractMoney(merchantGoodsEntitlement, a.platformGoodsDiscount);
  if (merchantGoodsEntitlement.minorAmount < 0 || customerGoodsPayment.minorAmount < 0) throw new AllocationError("EXCESS_GOODS_DISCOUNT");
  if (a.merchantCommission.minorAmount > merchantGoodsEntitlement.minorAmount) throw new AllocationError("EXCESS_COMMISSION");
  const merchantPayable = addMoney(subtractMoney(merchantGoodsEntitlement, a.merchantCommission), a.merchantOtherCharges);
  const customerTotal = addMoney(
    customerGoodsPayment,
    a.serviceFee,
    a.customerDeliveryFee,
    a.driverTip,
    a.merchantOtherCharges,
    a.platformOtherCharges,
    a.thirdPartyOtherCharges
  );
  const deliveryMargin = subtractMoney(a.customerDeliveryFee, a.driverEarning);
  const deliverySurplus = deliveryMargin.minorAmount > 0 ? deliveryMargin : zero2;
  const deliverySubsidy = deliveryMargin.minorAmount < 0 ? subtractMoney(zero2, deliveryMargin) : zero2;
  const platformNetContribution = addMoney(
    a.merchantCommission,
    a.serviceFee,
    a.platformOtherCharges,
    deliveryMargin,
    subtractMoney(zero2, a.platformGoodsDiscount)
  );
  const driverTotalEntitlement = addMoney(a.driverEarning, a.driverTip);
  const cod = raw.paymentMethod === "COD";
  const driverWalletHold = cod ? addMoney(
    customerGoodsPayment,
    a.serviceFee,
    deliverySurplus,
    a.merchantOtherCharges,
    a.platformOtherCharges,
    a.thirdPartyOtherCharges
  ) : zero2;
  const driverCashRetained = cod ? subtractMoney(customerTotal, driverWalletHold) : zero2;
  const driverCashTipRetained = cod ? a.driverTip : zero2;
  const driverCashEarningRetained = cod ? subtractMoney(driverCashRetained, a.driverTip) : zero2;
  const driverWalletEarningCredit = cod ? deliverySubsidy : a.driverEarning;
  const driverWalletTipCredit = cod ? zero2 : a.driverTip;
  const driverWalletCreditTotal = addMoney(driverWalletEarningCredit, driverWalletTipCredit);
  const platformCollection = cod ? driverWalletHold : customerTotal;
  const platformFundsAfterDriverCredit = subtractMoney(platformCollection, driverWalletCreditTotal);
  const platformSubsidy = addMoney(deliverySubsidy, a.platformGoodsDiscount);
  return Object.freeze({
    ruleVersion: "ORDER_ALLOCATION_V1",
    basis: "SUCCESSFUL_DELIVERY_PROPOSAL",
    paymentMethod: raw.paymentMethod,
    customerGoodsPayment,
    customerTotal,
    merchantGoodsEntitlement,
    merchantPayable,
    merchantCommission: a.merchantCommission,
    thirdPartyPayable: a.thirdPartyOtherCharges,
    driverEarningEntitlement: a.driverEarning,
    driverTipEntitlement: a.driverTip,
    driverTotalEntitlement,
    deliveryMargin,
    deliverySurplus,
    deliverySubsidy,
    platformGoodsDiscountFunding: a.platformGoodsDiscount,
    platformSubsidy,
    platformNetContribution,
    driverWalletHold,
    driverCashRetained,
    driverCashEarningRetained,
    driverCashTipRetained,
    driverWalletEarningCredit,
    driverWalletTipCredit,
    driverWalletCreditTotal,
    platformCollection,
    platformFundsAfterDriverCredit
  });
}

// backend/wallet-service/src/driverOffer.ts
var DriverOfferError = class extends Error {
  constructor(code) {
    super(code);
    this.code = code;
    this.name = "DriverOfferError";
  }
};
var fail2 = (code = "INVALID_DRIVER_OFFER") => {
  throw new DriverOfferError(code);
};
function row2(value, keys) {
  if (!value || typeof value !== "object" || Array.isArray(value)) return fail2();
  const r = value;
  if (Object.keys(r).sort().join(",") !== [...keys].sort().join(",")) return fail2();
  return r;
}
function id(value) {
  if (typeof value !== "string" || !/^[A-Za-z0-9_.:-]{1,150}$/.test(value)) return fail2();
  return value;
}
function integer4(value, min = 1, max = Number.MAX_SAFE_INTEGER) {
  if (typeof value !== "number" || !Number.isSafeInteger(value) || value < min || value > max) return fail2();
  return value;
}
function time(value) {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(value)) return fail2();
  const ms = Date.parse(value);
  if (!Number.isFinite(ms) || new Date(ms).toISOString() !== value) return fail2();
  return ms;
}
function point(value) {
  const p = row2(value, ["latitude", "longitude"]);
  if (typeof p.latitude !== "number" || !Number.isFinite(p.latitude) || Math.abs(p.latitude) > 90 || typeof p.longitude !== "number" || !Number.isFinite(p.longitude) || Math.abs(p.longitude) > 180) return fail2();
  return { latitude: p.latitude, longitude: p.longitude };
}
var equal2 = (a, b) => quoteCanonical(a) === quoteCanonical(b);
function boundRoute(value) {
  const r = row2(value, ["schemaVersion", "origin", "destination", "profile", "normalization", "route"]);
  if (r.schemaVersion !== 1 || !["driving", "driving-traffic"].includes(r.profile) || r.normalization !== "CEIL_METERS_SECONDS_V1") return fail2();
  if (r.route?.quality !== "ROAD" || r.route.fallbackPolicyId !== null || r.route.source !== "MAPBOX_DIRECTIONS_V5") return fail2();
  return { ...r, origin: point(r.origin), destination: point(r.destination) };
}
function validateDriverOfferOrderSnapshot(value) {
  const o = row2(value, [
    "snapshotId",
    "revision",
    "orderId",
    "branchId",
    "merchantId",
    "zoneId",
    "cityId",
    "governorateId",
    "branchPoint",
    "customerPoint",
    "confirmedCustomerTotal",
    "allocation",
    "paymentEvidence"
  ]);
  for (const field of ["snapshotId", "orderId", "branchId", "merchantId", "zoneId", "cityId", "governorateId"]) id(o[field]);
  integer4(o.revision);
  const a = row2(o.allocation, [
    "allocationSchemaVersion",
    "paymentMethod",
    "goodsGross",
    "merchantGoodsDiscount",
    "platformGoodsDiscount",
    "merchantCommission",
    "serviceFee",
    "customerDeliveryFee",
    "driverTip",
    "merchantOtherCharges",
    "platformOtherCharges",
    "thirdPartyOtherCharges"
  ]);
  const allocation = allocateOrder({ ...a, driverEarning: moneyFromMinor(0) });
  const total = readMoney(o.confirmedCustomerTotal);
  if (!equal2(total, allocation.customerTotal)) return fail2();
  if (a.paymentMethod === "PREPAID") {
    const payment = row2(o.paymentEvidence, ["reference", "verifiedAt", "amount"]);
    id(payment.reference);
    time(payment.verifiedAt);
    if (!equal2(readMoney(payment.amount), total)) return fail2();
  } else if (o.paymentEvidence !== null) return fail2();
  return { ...o, branchPoint: point(o.branchPoint), customerPoint: point(o.customerPoint), confirmedCustomerTotal: total };
}
function freeze(value) {
  if (value && typeof value === "object") {
    for (const child of Object.values(value)) freeze(child);
    Object.freeze(value);
  }
  return value;
}
var copy = (value) => JSON.parse(JSON.stringify(value));
function buildDriverOffer(value) {
  const recoveryFields = value && typeof value === "object" && Object.prototype.hasOwnProperty.call(value, "dispatchRecovery") ? ["dispatchRecovery"] : [];
  const input = row2(value, ["schemaVersion", "offerId", "assignment", "driver", "order", "policy", "pickupRoute", "deliveryRoute", "at", "ttlSeconds", ...recoveryFields]);
  if (input.schemaVersion !== 1 || Buffer.byteLength(JSON.stringify(input)) > 2e5) return fail2();
  const source = copy(input), at = time(source.at), ttl = integer4(source.ttlSeconds, 1, 900);
  id(source.offerId);
  const assignment = row2(source.assignment, ["id", "version", "expiresAt"]);
  id(assignment.id);
  integer4(assignment.version);
  const driver = row2(source.driver, ["id", "subjectId", "vehicleType", "positionVersion", "point", "observedAt", "expiresAt"]);
  for (const name of ["id", "subjectId", "vehicleType"]) id(driver[name]);
  integer4(driver.positionVersion);
  if (time(driver.observedAt) > at || time(driver.expiresAt) <= at) return fail2("DRIVER_OFFER_EXPIRED");
  const order = validateDriverOfferOrderSnapshot(source.order), policy = row2(source.policy, ["version", "rules"]);
  integer4(policy.version);
  if (order.paymentEvidence && time(order.paymentEvidence.verifiedAt) > at) return fail2();
  const pickupRoute = boundRoute(source.pickupRoute), deliveryRoute = boundRoute(source.deliveryRoute);
  if (pickupRoute.profile !== deliveryRoute.profile || !equal2(point(driver.point), pickupRoute.origin) || !equal2(pickupRoute.destination, order.branchPoint) || !equal2(deliveryRoute.origin, order.branchPoint) || !equal2(deliveryRoute.destination, order.customerPoint)) return fail2("DRIVER_OFFER_SCOPE_MISMATCH");
  const context2 = {
    branchId: order.branchId,
    merchantId: order.merchantId,
    zoneId: order.zoneId,
    cityId: order.cityId,
    governorateId: order.governorateId,
    vehicleType: driver.vehicleType
  };
  const baseCalculation = calculateDriverEarning({
    schemaVersion: 1,
    at: source.at,
    context: context2,
    rules: policy.rules,
    pickupRoute: pickupRoute.route,
    deliveryRoute: deliveryRoute.route
  });
  let recoveryBonus;
  if (recoveryFields.length) {
    const recovery = row2(source.dispatchRecovery, ["boostBasisPoints", "maximumPickupEtaSeconds", "budgetMinor"]);
    if (assignment.version !== 5 || order.allocation.paymentMethod !== "COD" || baseCalculation.pickupRoute.durationSeconds > integer4(recovery.maximumPickupEtaSeconds, 1, 7200)) return fail2();
    const basis = integer4(recovery.boostBasisPoints, 1, 1e4);
    const budget = integer4(recovery.budgetMinor, 1e3);
    const rounding = baseCalculation.components.finalRounding ?? { incrementIqd: 1, mode: "HALF_AWAY_FROM_ZERO" };
    const base = baseCalculation.driverEarning;
    const requestedBonus = multiplyMoney(base, basis, 1e4, "HALF_AWAY_FROM_ZERO");
    const roundedEarning = quantizeWholeIqd(addMoney(base, requestedBonus), rounding);
    const roundedBonus = subtractMoney(roundedEarning, base);
    const step = BigInt(rounding.incrementIqd) * 1000n;
    const roundedBudget = Number(BigInt(budget) / step * step);
    recoveryBonus = moneyFromMinor(Math.min(roundedBonus.minorAmount, roundedBudget));
  }
  const calculation = {
    ...baseCalculation,
    ...recoveryBonus ? { recoveryBonus, driverEarning: addMoney(baseCalculation.driverEarning, recoveryBonus) } : {}
  };
  const selectedRule = policy.rules.find((r) => r.id === calculation.rule.id && r.version === calculation.rule.version);
  const expiresAt = Math.min(
    at + ttl * 1e3,
    time(assignment.expiresAt),
    time(driver.expiresAt),
    time(pickupRoute.route.expiresAt),
    time(deliveryRoute.route.expiresAt),
    selectedRule.effectiveTo === null ? Infinity : time(selectedRule.effectiveTo)
  );
  if (expiresAt <= at) return fail2("DRIVER_OFFER_EXPIRED");
  const allocation = allocateOrder({ ...order.allocation, driverEarning: calculation.driverEarning });
  if (!equal2(allocation.customerTotal, order.confirmedCustomerTotal)) return fail2();
  const content = {
    schemaVersion: 1,
    kind: "DRIVER_OFFER_PROPOSAL",
    offerId: source.offerId,
    createdAt: source.at,
    expiresAt: new Date(expiresAt).toISOString(),
    driverId: driver.id,
    driverSubjectId: driver.subjectId,
    orderId: order.orderId,
    branchId: order.branchId,
    assignmentId: assignment.id,
    assignmentVersion: assignment.version,
    snapshotId: order.snapshotId,
    orderRevision: order.revision,
    snapshotHash: quoteHash(order),
    policyVersion: policy.version,
    ruleHash: quoteHash(selectedRule),
    calculation,
    allocation,
    source
  };
  return freeze({ ...content, digest: quoteHash(content) });
}

// backend/wallet-service/src/cashRounding.ts
var fail3 = () => {
  throw Object.assign(Error("INVALID_CASH_ROUNDING"), { code: "INVALID_CASH_ROUNDING" });
};
function validateCashRoundingPolicy(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) return fail3();
  const r = value;
  if (Object.keys(r).sort().join(",") !== "enabled,incrementIqd,minimumConflict,minimumServiceFeeIqd,mode,schemaVersion" || r.schemaVersion !== 1 || typeof r.enabled !== "boolean" || !["UP", "DOWN", "NEAREST"].includes(r.mode) || !Number.isSafeInteger(r.incrementIqd) || r.incrementIqd < 1 || r.incrementIqd > 1e4 || !Number.isSafeInteger(r.minimumServiceFeeIqd) || r.minimumServiceFeeIqd < 250 || r.minimumServiceFeeIqd > 1e4 || r.minimumConflict !== "NEXT_COLLECTIBLE_TOTAL") return fail3();
  return { ...r };
}
function calculateCashRounding(input) {
  const policy = validateCashRoundingPolicy(input.policy);
  if (!Number.isSafeInteger(input.version) || input.version < 1 || !["COD", "PREPAID"].includes(input.paymentMethod)) return fail3();
  const before = readMoney(input.customerTotal), base = readMoney(input.baseServiceFee);
  toWholeIqdExact(before);
  toWholeIqdExact(base);
  if (base.minorAmount < 0 || before.minorAmount < base.minorAmount) return fail3();
  const applied = policy.enabled && input.paymentMethod === "COD";
  let requested = before, final = before, minimumOverride = false;
  if (applied) {
    requested = quantizeWholeIqd(before, { incrementIqd: policy.incrementIqd, mode: policy.mode === "UP" ? "CEILING" : policy.mode === "DOWN" ? "TOWARD_ZERO" : "HALF_AWAY_FROM_ZERO" });
    const threshold = addMoney(subtractMoney(before, base), fromWholeIqd(policy.minimumServiceFeeIqd));
    final = requested;
    if (final.minorAmount < threshold.minorAmount) {
      final = quantizeWholeIqd(threshold, { incrementIqd: policy.incrementIqd, mode: "CEILING" });
      minimumOverride = true;
    }
  }
  const adjustment = subtractMoney(final, before), serviceFee = addMoney(base, adjustment);
  const body = { schemaVersion: 1, kind: "CASH_ROUNDING_EVIDENCE", policy: { version: input.version, digest: quoteHash(policy), values: policy }, paymentMethod: input.paymentMethod, applied, baseServiceFee: base, requestedCustomerTotal: requested, customerTotalBefore: before, adjustment, serviceFee, customerTotal: final, minimumOverride, minimumOverrideReason: minimumOverride ? "MINIMUM_SERVICE_FEE_REQUIRES_NEXT_COLLECTIBLE_TOTAL" : null, beneficiary: adjustment.minorAmount > 0 ? "PLATFORM" : adjustment.minorAmount < 0 ? "CUSTOMER" : "NONE" };
  return { ...body, digest: quoteHash(body) };
}
function verifyCashRoundingEvidence(value) {
  if (!value || typeof value !== "object") return fail3();
  const r = value;
  const rebuilt = calculateCashRounding({ policy: r.policy?.values, version: r.policy?.version, paymentMethod: r.paymentMethod, customerTotal: r.customerTotalBefore, baseServiceFee: r.baseServiceFee });
  if (quoteCanonical(rebuilt) !== quoteCanonical(value)) return fail3();
  return rebuilt;
}

// backend/wallet-service/src/deliveryFundingComposition.ts
var fail4 = () => {
  throw Error("INVALID_DELIVERY_FUNDING_COMPOSITION");
};
function composeDeliveryFunding(agreement, promotion) {
  if (agreement?.allocation?.schemaVersion !== 2 || promotion?.allocation?.schemaVersion !== 1 || agreement.components || promotion.components) return fail4();
  const a = agreement.allocation, p = promotion.allocation;
  const n = (v) => {
    const m = readMoney(v);
    if (m.minorAmount < 0) return fail4();
    return m.minorAmount;
  };
  for (const f of [agreement, promotion]) {
    if (Object.keys(f).sort().join(",") !== "allocation,policyPin" || Object.keys(f.policyPin ?? {}).sort().join(",") !== "policyId,termsHash,version" || typeof f.policyPin.policyId !== "string" || !Number.isSafeInteger(f.policyPin.version) || f.policyPin.version < 1 || !/^[a-f0-9]{64}$/.test(f.policyPin.termsHash)) return fail4();
    const x = f.allocation;
    if (Object.keys(x).sort().join(",") !== "customerFee,merchantShare,platformShare,referenceFee,schemaVersion,subsidy") return fail4();
    const ref = n(x.referenceFee), fee = n(x.customerFee), sub = n(x.subsidy);
    if (sub !== (x.schemaVersion === 2 ? Math.max(0, ref - fee) : ref - fee) || n(x.merchantShare) + n(x.platformShare) !== sub) return fail4();
  }
  if (n(a.customerFee) !== n(p.referenceFee) || n(p.subsidy) <= 0) return fail4();
  const sum = (key) => {
    const value = n(a[key]) + n(p[key]);
    if (!Number.isSafeInteger(value)) return fail4();
    return moneyFromMinor(value);
  };
  return { policyPin: agreement.policyPin, allocation: { schemaVersion: 3, referenceFee: a.referenceFee, customerFee: p.customerFee, subsidy: sum("subsidy"), merchantShare: sum("merchantShare"), platformShare: sum("platformShare") }, components: [agreement, promotion] };
}
function verifyDeliveryFundingComposition(value) {
  if (!Array.isArray(value?.components) || value.components.length !== 2) return fail4();
  const rebuilt = composeDeliveryFunding(value.components[0], value.components[1]);
  if (quoteCanonical(value) !== quoteCanonical(rebuilt)) return fail4();
  return rebuilt;
}

// backend/wallet-service/src/deliveryFundedAllocation.ts
var DeliveryFundedAllocationError = class extends Error {
  constructor(code) {
    super(code);
    this.code = code;
    this.name = "DeliveryFundedAllocationError";
  }
};
var fail5 = (code = "INVALID_DELIVERY_FUNDED_ALLOCATION") => {
  throw new DeliveryFundedAllocationError(code);
};
function exact(v, keys) {
  if (!v || typeof v !== "object" || Array.isArray(v) || Object.keys(v).sort().join(",") !== [...keys].sort().join(",")) return fail5();
  return v;
}
function amount2(v) {
  const m = readMoney(v);
  if (m.minorAmount < 0) return fail5();
  return m;
}
var positive = (m) => m.minorAmount > 0 ? m : moneyFromMinor(0);
function allocateDeliveryFundedOrder(value) {
  try {
    const r = exact(value, ["allocationSchemaVersion", "base", "deliveryFunding"]);
    if (r.allocationSchemaVersion !== 2) return fail5();
    const composite = r.deliveryFunding?.allocation?.schemaVersion === 3;
    if (composite) verifyDeliveryFundingComposition(r.deliveryFunding);
    const funding = exact(r.deliveryFunding, ["policyPin", "allocation", ...composite ? ["components"] : []]), pin = exact(funding.policyPin, ["policyId", "version", "termsHash"]);
    if (!(quoteEntityIdValid(pin.policyId) || typeof pin.policyId === "string" && pin.policyId.startsWith("PLATFORM_BENEFIT#") && quoteEntityIdValid(pin.policyId.slice("PLATFORM_BENEFIT#".length))) || !Number.isSafeInteger(pin.version) || pin.version < 1 || typeof pin.termsHash !== "string" || !/^[a-f0-9]{64}$/.test(pin.termsHash)) return fail5();
    const a = exact(funding.allocation, ["schemaVersion", "referenceFee", "customerFee", "subsidy", "merchantShare", "platformShare"]);
    if (![1, 2, 3].includes(a.schemaVersion)) return fail5();
    const referenceFee = amount2(a.referenceFee), customerFee = amount2(a.customerFee), subsidy = amount2(a.subsidy), merchantShare = amount2(a.merchantShare), platformShare = amount2(a.platformShare);
    if ((a.schemaVersion === 3 ? subsidy.minorAmount : a.schemaVersion === 2 ? Math.max(0, referenceFee.minorAmount - customerFee.minorAmount) : subtractMoney(referenceFee, customerFee).minorAmount) !== subsidy.minorAmount || addMoney(merchantShare, platformShare).minorAmount !== subsidy.minorAmount) return fail5("DELIVERY_FUNDING_MISMATCH");
    const base = allocateOrder(r.base);
    if (readMoney(r.base.customerDeliveryFee).minorAmount !== customerFee.minorAmount) return fail5("DELIVERY_FUNDING_MISMATCH");
    const merchantPayable = subtractMoney(base.merchantPayable, merchantShare);
    if (merchantPayable.minorAmount < 0) return fail5("MERCHANT_DELIVERY_SUPPORT_EXCEEDS_PAYABLE");
    const baselineDeliveryMargin = subtractMoney([2, 3].includes(a.schemaVersion) ? addMoney(customerFee, subsidy) : referenceFee, base.driverEarningEntitlement);
    const deliveryNetContribution = subtractMoney(baselineDeliveryMargin, platformShare);
    const platformNetContribution = addMoney(base.platformNetContribution, merchantShare);
    const sum = addMoney(merchantPayable, base.driverTotalEntitlement, base.thirdPartyPayable, platformNetContribution);
    if (sum.minorAmount !== base.customerTotal.minorAmount) return fail5("DELIVERY_ALLOCATION_UNBALANCED");
    const netDeliverySubsidy = positive(subtractMoney(base.deliverySubsidy, merchantShare));
    const retained = { policyId: pin.policyId, version: pin.version, termsHash: pin.termsHash };
    return Object.freeze({
      ...base,
      ruleVersion: "ORDER_ALLOCATION_V2_DELIVERY_FUNDING",
      merchantPayableBeforeDeliverySupport: base.merchantPayable,
      merchantPayable,
      merchantDeliverySupport: merchantShare,
      platformDeliveryPromotionFunding: platformShare,
      platformPromotionCashReservation: addMoney(base.platformGoodsDiscountFunding, platformShare),
      referenceDeliveryFee: referenceFee,
      customerDeliveryFee: customerFee,
      deliveryPromotionSubsidy: subsidy,
      baselineDeliveryMargin,
      platformBaselineDeliverySubsidy: positive(subtractMoney(moneyFromMinor(0), baselineDeliveryMargin)),
      deliveryNetContribution,
      grossDeliveryShortfall: base.deliverySubsidy,
      deliverySubsidy: netDeliverySubsidy,
      platformSubsidy: addMoney(netDeliverySubsidy, base.platformGoodsDiscountFunding),
      platformNetContribution,
      deliveryFundingPin: Object.freeze(retained)
    });
  } catch (e) {
    if (e instanceof DeliveryFundedAllocationError) throw e;
    return fail5();
  }
}

// backend/wallet-service/src/fullCashSettlement.ts
var FULL_CASH_SETTLEMENT_MODEL = "FULL_CASH_AT_DELIVERY_V1";
var FullCashSettlementError = class extends Error {
  constructor(code) {
    super(code);
    this.code = code;
    this.name = "FullCashSettlementError";
  }
};
var fail6 = (code = "INVALID_FULL_CASH_SETTLEMENT") => {
  throw new FullCashSettlementError(code);
};
var clone = (value) => JSON.parse(JSON.stringify(value));
function freeze2(value) {
  if (value && typeof value === "object") {
    Object.values(value).forEach(freeze2);
    Object.freeze(value);
  }
  return value;
}
var positive2 = (value) => value.minorAmount > 0 ? value : moneyFromMinor(0);
var minimum = (a, b) => moneyFromMinor(Math.min(a.minorAmount, b.minorAmount));
function prepareFullCashSettlement(value) {
  if (!value || typeof value !== "object" || Array.isArray(value) || !["base,deliveryFunding,settlementSchemaVersion", "base,deliveryFunding,recoveryBonus,settlementSchemaVersion"].includes(Object.keys(value).sort().join(","))) return fail6();
  const source = clone(value);
  if (source.settlementSchemaVersion !== 1) return fail6();
  const economic = source.deliveryFunding === null ? allocateOrder(source.base) : allocateDeliveryFundedOrder({ allocationSchemaVersion: 2, base: source.base, deliveryFunding: source.deliveryFunding });
  const cod = economic.paymentMethod === "COD", zero2 = moneyFromMinor(0);
  if (Object.prototype.hasOwnProperty.call(source, "recoveryBonus")) {
    const bonus = readMoney(source.recoveryBonus);
    if (!cod || bonus.minorAmount < 0 || bonus.minorAmount % 1e3 || bonus.minorAmount > economic.driverEarningEntitlement.minorAmount) return fail6();
  }
  const driverCashRetained = cod ? minimum(economic.customerTotal, economic.driverTotalEntitlement) : zero2;
  const driverWalletHold = cod ? positive2(subtractMoney(economic.customerTotal, economic.driverTotalEntitlement)) : zero2;
  const driverWalletCreditTotal = subtractMoney(economic.driverTotalEntitlement, driverCashRetained);
  const driverCashTipRetained = cod ? minimum(economic.driverTipEntitlement, driverCashRetained) : zero2;
  const driverWalletTipCredit = subtractMoney(economic.driverTipEntitlement, driverCashTipRetained);
  const platformCollection = cod ? driverWalletHold : economic.customerTotal;
  const allocation = {
    ...economic,
    ruleVersion: "ORDER_ALLOCATION_V3_FULL_CASH",
    driverCashRetained,
    driverWalletHold,
    driverWalletCreditTotal,
    driverCashTipRetained,
    driverWalletTipCredit,
    driverCashEarningRetained: subtractMoney(driverCashRetained, driverCashTipRetained),
    driverWalletEarningCredit: subtractMoney(driverWalletCreditTotal, driverWalletTipCredit),
    platformCollection,
    platformFundsAfterDriverCredit: subtractMoney(platformCollection, driverWalletCreditTotal)
  };
  if (quoteCanonical(addMoney(
    allocation.merchantPayable,
    allocation.driverTotalEntitlement,
    allocation.thirdPartyPayable,
    allocation.platformNetContribution
  )) !== quoteCanonical(allocation.customerTotal) || quoteCanonical(addMoney(allocation.driverCashRetained, allocation.driverWalletCreditTotal)) !== quoteCanonical(allocation.driverTotalEntitlement) || quoteCanonical(subtractMoney(platformCollection, driverWalletCreditTotal)) !== quoteCanonical(addMoney(allocation.merchantPayable, allocation.thirdPartyPayable, allocation.platformNetContribution))) return fail6("FULL_CASH_CONSERVATION_FAILED");
  const content = {
    schemaVersion: 3,
    kind: "FULL_CASH_SETTLEMENT_ALLOCATION",
    settlementModel: FULL_CASH_SETTLEMENT_MODEL,
    source,
    allocation
  };
  return freeze2({ ...content, digest: quoteHash(content) });
}
function verifyFullCashSettlement(value) {
  const saved = value;
  const rebuilt = prepareFullCashSettlement(saved?.source);
  if (quoteCanonical(saved) !== quoteCanonical(rebuilt)) return fail6("FULL_CASH_SETTLEMENT_CHANGED");
  return rebuilt;
}
function prepareFullCashJournal(value, cashRounding) {
  const proposal = verifyFullCashSettlement(value), a = proposal.allocation, source = proposal.source;
  const delivery = source.deliveryFunding !== null;
  const goodsFunding = readMoney(a.platformGoodsDiscountFunding);
  const deliveryFunding = delivery ? readMoney(a.platformDeliveryPromotionFunding) : moneyFromMinor(0);
  const recoveryBonus = source.recoveryBonus ? readMoney(source.recoveryBonus) : moneyFromMinor(0);
  const baselineMargin = addMoney(delivery ? readMoney(a.baselineDeliveryMargin) : readMoney(a.deliveryMargin), recoveryBonus);
  const lines = [];
  function post(account, side, value2) {
    const amount3 = readMoney(value2);
    if (amount3.minorAmount < 0) return fail6("FULL_CASH_NEGATIVE_POSTING");
    if (amount3.minorAmount) lines.push({ account, side, amount: amount3 });
  }
  post(a.paymentMethod === "COD" ? "DRIVER_PREPAID_COLLATERAL" : "PAYMENT_PROVIDER_CLEARING", "DEBIT", a.platformCollection);
  post("MERCHANT_PAYABLE", "CREDIT", a.merchantPayable);
  post("DRIVER_WALLET_PAYABLE", "CREDIT", a.driverWalletCreditTotal);
  post("THIRD_PARTY_PAYABLE", "CREDIT", a.thirdPartyPayable);
  post("MERCHANT_COMMISSION_REVENUE", "CREDIT", a.merchantCommission);
  const cash = cashRounding === void 0 ? null : verifyCashRoundingEvidence(cashRounding);
  if (cash && (cash.paymentMethod !== a.paymentMethod || cash.customerTotal.minorAmount !== a.customerTotal.minorAmount || cash.serviceFee.minorAmount !== readMoney(source.base.serviceFee).minorAmount)) return fail6("CASH_ROUNDING_SETTLEMENT_MISMATCH");
  post("SERVICE_FEE_REVENUE", "CREDIT", cash ? cash.baseServiceFee : readMoney(source.base.serviceFee));
  if (cash) post("CASH_ROUNDING_SERVICE_ADJUSTMENT", cash.adjustment.minorAmount < 0 ? "DEBIT" : "CREDIT", moneyFromMinor(Math.abs(cash.adjustment.minorAmount)));
  post("PLATFORM_OTHER_REVENUE", "CREDIT", readMoney(source.base.platformOtherCharges));
  post("PLATFORM_GOODS_PROMOTION_EXPENSE", "DEBIT", goodsFunding);
  post("PLATFORM_DELIVERY_PROMOTION_EXPENSE", "DEBIT", deliveryFunding);
  post("DISPATCH_RECOVERY_BONUS_EXPENSE", "DEBIT", recoveryBonus);
  post(
    baselineMargin.minorAmount < 0 ? "BASE_DELIVERY_SUBSIDY_EXPENSE" : "BASE_DELIVERY_MARGIN_REVENUE",
    baselineMargin.minorAmount < 0 ? "DEBIT" : "CREDIT",
    moneyFromMinor(Math.abs(baselineMargin.minorAmount))
  );
  const debit = addMoney(...lines.filter((l) => l.side === "DEBIT").map((l) => l.amount));
  const credit = addMoney(...lines.filter((l) => l.side === "CREDIT").map((l) => l.amount));
  if (debit.minorAmount !== credit.minorAmount) return fail6("FULL_CASH_JOURNAL_UNBALANCED");
  const content = {
    schemaVersion: 1,
    kind: "FULL_CASH_POSTING_PROPOSAL",
    settlementModel: proposal.settlementModel,
    allocationDigest: proposal.digest,
    paymentMethod: a.paymentMethod,
    ...cash ? { cashRounding: cash } : {},
    lines,
    debit,
    credit,
    funding: {
      platformGoodsPromotion: goodsFunding,
      platformDeliveryPromotion: deliveryFunding,
      merchantDeliverySupport: delivery ? readMoney(a.merchantDeliverySupport) : moneyFromMinor(0),
      platformNetContribution: a.platformNetContribution,
      platformNetFundingObligation: positive2(subtractMoney(moneyFromMinor(0), a.platformNetContribution)),
      driverWalletCreditDueAtCompletion: a.driverWalletCreditTotal
    },
    canPost: false,
    paymentVerified: false,
    walletMutationPerformed: false
  };
  return freeze2({ ...content, digest: quoteHash(content) });
}

// backend/wallet-service/src/fullCashOffer.ts
var fail7 = (code = "INVALID_FULL_CASH_OFFER") => {
  throw Object.assign(Error(code), { code });
};
var copy2 = (v) => JSON.parse(JSON.stringify(v));
function freeze3(v) {
  if (v && typeof v === "object") {
    Object.values(v).forEach(freeze3);
    Object.freeze(v);
  }
  return v;
}
function exact2(value, keys) {
  if (!value || typeof value !== "object" || Array.isArray(value) || Object.keys(value).sort().join(",") !== [...keys].sort().join(",")) return fail7();
  return value;
}
function prepareFullCashOrderSnapshot(value) {
  const r = exact2(value, ["order", "deliveryFunding"]), order = validateDriverOfferOrderSnapshot(copy2(r.order));
  prepareFullCashSettlement({
    settlementSchemaVersion: 1,
    base: { ...order.allocation, driverEarning: moneyFromMinor(0) },
    deliveryFunding: r.deliveryFunding
  });
  const body = {
    schemaVersion: 3,
    kind: "ORDER_FULL_CASH_SNAPSHOT",
    settlementModel: FULL_CASH_SETTLEMENT_MODEL,
    order,
    deliveryFunding: copy2(r.deliveryFunding)
  };
  return freeze3({ ...body, digest: quoteHash(body) });
}
function buildFullCashOffer(value) {
  const r = exact2(value, ["schemaVersion", "base", "deliveryFunding"]);
  if (r.schemaVersion !== 3) return fail7();
  const baseOffer = buildDriverOffer(r.base);
  if (baseOffer.allocation.paymentMethod !== "COD") return fail7("FULL_CASH_VERIFIED_PAYMENT_READER_REQUIRED");
  const snapshot = prepareFullCashOrderSnapshot({ order: baseOffer.source.order, deliveryFunding: r.deliveryFunding });
  const settlement = prepareFullCashSettlement({
    settlementSchemaVersion: 1,
    base: { ...baseOffer.source.order.allocation, driverEarning: baseOffer.calculation.driverEarning },
    deliveryFunding: snapshot.deliveryFunding,
    ...baseOffer.calculation.recoveryBonus ? { recoveryBonus: baseOffer.calculation.recoveryBonus } : {}
  });
  const body = {
    schemaVersion: 3,
    kind: "DRIVER_FULL_CASH_OFFER",
    settlementModel: FULL_CASH_SETTLEMENT_MODEL,
    baseOffer,
    financialSnapshot: snapshot,
    settlement
  };
  return freeze3({ ...body, digest: quoteHash(body) });
}
// Annotate the CommonJS export names for ESM import in node:
0 && (module.exports = {
  buildDriverOffer,
  buildFullCashOffer,
  decideDispatchTransition,
  dispatchValuesForOrder,
  dispatchWaveCount,
  dispatchWaveDuration,
  dispatchWaveRule,
  pinnedFinancialWaveFence,
  prepareFullCashJournal,
  prepareFullCashSettlement,
  validateDispatchPolicy
});
