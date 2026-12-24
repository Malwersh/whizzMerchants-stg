const {giftTerms, validatePublishedGift} = require('./gift-offer');
const discountEngine=require('../shared/discount-engine');
const {validatePublishedBuyGet}=require('./published-buy-get');
const {patchTerms,supported,removed,hasDiscountCustomizations,discountGoodsSelection}=require('../shared/discount-contract');
const {revision,fence,digest}=require('../shared/campaign-version');
const {merchantLifecycleClient,merchantHandler,merchantRequestContext}=require('../shared/merchant-lifecycle');
const { DynamoDBClient } = require('@aws-sdk/client-dynamodb');
const { DynamoDBDocumentClient, GetCommand, PutCommand, UpdateCommand, QueryCommand, ScanCommand, DeleteCommand, TransactWriteCommand } = require('@aws-sdk/lib-dynamodb');
const { CognitoIdentityProviderClient, GetUserCommand } = require('@aws-sdk/client-cognito-identity-provider');
const { randomUUID } = require('node:crypto');
const goodsBudget = require('../shared/goods-campaign-budget');
const sharingLock = require('../shared/shared-discount-lock');
const { normalizePrivateOfferCode, merchantCodeClaim, merchantCodeConflict } = require('./merchant_offer_codes');
const { merchantRead, parseTemplateRef, verifyTemplateWrite } = require('./merchant_offer_templates');
const { manageOwnerOfferDrafts } = require('./owner_offer_drafts');

// JWT decode for ID token handling
function decodeJWT(token) {
    try {
        const base64Payload = token.split('.')[1];
        const payload = Buffer.from(base64Payload, 'base64').toString();
        return JSON.parse(payload);
    } catch (error) {
        console.error('Error decoding JWT:', error);
        return null;
    }
}

// Helper function to create API Gateway response
function createResponse(statusCode, body) {
    return {
        statusCode: statusCode,
        headers: {
            'Content-Type': 'application/json',
            'Access-Control-Allow-Origin': '*',
            'Access-Control-Allow-Headers': 'Content-Type,X-Amz-Date,Authorization,X-Api-Key,X-Amz-Security-Token',
            'Access-Control-Allow-Methods': 'GET,POST,PUT,DELETE,OPTIONS'
        },
        body: JSON.stringify(body)
    };
}

function discountFailure(error,message){const conflict=['TransactionCanceledException','ConditionalCheckFailedException'].includes(error.name);return createResponse(error.status||(conflict?409:500),{success:false,code:error.status?error.message:conflict?'VERSION_OR_STATE_CONFLICT':'DISCOUNT_WRITE_FAILED',message:error.message==='OFFER_CODE_IN_USE'?'كود الخصم مستخدم. اختر كودًا آخر.':error.message==='OFFER_CODES_UNAVAILABLE'?'نشر العروض بكود خاص غير متاح حاليًا. يمكنك حفظ المسودة.':error.message==='INVALID_DISCOUNT_USAGE_LIMIT'?'أدخل حدود الاستخدام كأعداد صحيحة أكبر من صفر، أو اتركها فارغة دون حد.':error.message==='SHARED_DISCOUNT_TERMS_LOCKED'?'هذا خصم مشترك معتمد؛ لا يمكن تعديل شروطه. أوقفه وأنشئ خصمًا جديدًا.':error.message==='SHARED_DISCOUNT_DELETE_FORBIDDEN'?'لا يمكن حذف سجل خصم مشترك. يمكنك إيقافه وإنشاء بديل.':error.message==='SHARED_DISCOUNT_RESTART_FORBIDDEN'?'هذا الخصم المشترك متوقف؛ أنشئ بديلًا بمشاركة وموافقة جديدتين.':conflict?'تغير الخصم أو استخدامه؛ أعد تحميل القائمة.':message});}

const {regionTerms} = require('./merchant_offer_regions');
function audienceTerms(data) {
    const value = data.merchantAudience;
    if (value === undefined || ['all','returning_v1','frequent_v1','lapsed_v1'].includes(value)) return value;
    throw Object.assign(Error('INVALID_OFFER_AUDIENCE'), {status: 400});
}
function firstOrderTerms(data) {
    const value = data.firstOrderAtOrganization;
    if (value === undefined || typeof value === 'boolean') return value;
    throw Object.assign(Error('INVALID_OFFER_AUDIENCE'), {status: 400});
}
function supportsMerchantAudience(offer) {
    if (!offer.merchantAudience) return true;
    if (offer.firstOrderOnly || offer.firstOrderAtOrganization || offer.type === 'freeDelivery') return false;
    if (offer.calculationMode !== 'perItem') return true;
    return offer.merchantAudience === 'frequent_v1' && Boolean(offer.privateCode);
}
function weeklyTerms(data) {
    const value = data.weeklySchedule;
    if (value === undefined) return undefined;
    if (!Array.isArray(value) || (value.length && !discountEngine.validWeeklySchedule(value))) {
        throw Object.assign(Error('INVALID_WEEKLY_SCHEDULE'), {status: 400});
    }
    return value.map(({day,startMinute,endMinute}) => ({day,startMinute,endMinute}));
}
function validateUsageTerms(data){for(const name of ['usageLimit','perCustomerLimit','maxDiscountAmount']){const value=data[name];if(value!==undefined&&value!==null&&(!Number.isSafeInteger(value)||value<1||value>1000000000))throw Object.assign(Error('INVALID_DISCOUNT_USAGE_LIMIT'),{status:400});}}

// Environment variables
const DISCOUNTS_TABLE = process.env.DISCOUNTS_TABLE || 'WhizzMerchants_Discounts';
const BUSINESSES_TABLE = process.env.BUSINESSES_TABLE || 'WhizzMerchants_Businesses';
const USER_POOL_ID = process.env.COGNITO_USER_POOL_ID;

exports.handler = async (event) => {
    console.log('Discount Management Handler - Event:', {method:event.httpMethod,path:event.path});

    // Instantiate AWS clients for this invocation
    const cognito = new CognitoIdentityProviderClient({ region: process.env.AWS_REGION || 'us-east-1' });
    const dynamoDbClient = new DynamoDBClient({ region: process.env.AWS_REGION || 'us-east-1' });
    const dynamodb = merchantLifecycleClient(DynamoDBDocumentClient.from(dynamoDbClient));

    const { httpMethod, path, pathParameters, headers } = event;

    if (path === '/discounts' && event.queryStringParameters?.view === 'campaigns') {
        return handleMultiBranchCampaign(DynamoDBDocumentClient.from(dynamoDbClient),event);
    }
    if (path === '/discounts' && event.queryStringParameters?.view === 'budget-movements') {
        return handleSingleOfferMovements(dynamodb,event);
    }

    if (path === '/discounts' && event.queryStringParameters?.view === 'offer-templates') {
        return handleOfferTemplates(dynamodb, httpMethod, event.queryStringParameters);
    }

    // Handle Base64 encoded request body from API Gateway
    let requestBody = event.body;
    if (event.isBase64Encoded && requestBody) {
        try {
            requestBody = Buffer.from(requestBody, 'base64').toString('utf-8');
            console.log('📝 Decoded Base64 request body');
        } catch (decodeError) {
            console.error('❌ Failed to decode Base64 body:', decodeError);
        }
    }

    try {
        // Extract token from Authorization header (can be access token or ID token)
        const authHeader = headers?.Authorization || headers?.authorization;
        if (!authHeader || !authHeader.startsWith('Bearer ')) {
            return createResponse(401, { success: false, message: 'Missing or invalid authorization header' });
        }

        const token = authHeader.replace('Bearer ', '');

        // Verify the token and get user info (handles both access tokens and ID tokens)
        console.log('Getting user info from token...');
        const userInfo = await getUserInfoFromToken(cognito, token);
        console.log('Authenticated merchant discount request');
        if (!userInfo) {
            return createResponse(401, { success: false, message: 'Invalid access token' });
        }

        // Get business info for user
        console.log('Getting business info for user...');
        const businessInfo = await getBusinessInfoForUser(dynamodb, userInfo);
        console.log('Scoped merchant discount request');
        if (!businessInfo) {
            return createResponse(404, { success: false, message: 'Business not found for user' });
        }

        if (path === '/discounts' && event.queryStringParameters?.view === 'drafts') {
            return await handleOwnerOfferDrafts(dynamodb, httpMethod, requestBody);
        }

        // Route the request based on HTTP method and path
        if (httpMethod === 'GET' && path === '/discounts') {
            return await handleGetDiscounts(dynamodb, businessInfo.businessId);
        } else if (httpMethod === 'POST' && path === '/discounts') {
            return await handleCreateDiscount(dynamodb, businessInfo.businessId, JSON.parse(requestBody || '{}'));
        } else if (httpMethod === 'GET' && pathParameters?.discountId) {
            return await handleGetDiscount(dynamodb, businessInfo.businessId, pathParameters.discountId);
        } else if (httpMethod === 'PUT' && pathParameters?.discountId) {
            const data = JSON.parse(requestBody || '{}');
            return data.action === 'END_GOODS_CAMPAIGN'
                ? await handleEndGoodsCampaign(DynamoDBDocumentClient.from(dynamoDbClient), businessInfo.businessId, pathParameters.discountId, data)
                : await handleUpdateDiscount(dynamodb, businessInfo.businessId, pathParameters.discountId, data);
        } else if (httpMethod === 'DELETE' && pathParameters?.discountId) {
            return await handleDeleteDiscount(dynamodb, businessInfo.businessId, pathParameters.discountId);
        } else if (httpMethod === 'PATCH' && pathParameters?.discountId && path.includes('/toggle-status')) {
            return await handleToggleDiscountStatus(dynamodb, businessInfo.businessId, pathParameters.discountId);
        } else if (httpMethod === 'POST' && path.includes('/validate-discount')) {
            return await handleValidateDiscount(dynamodb, businessInfo.businessId, JSON.parse(requestBody || '{}'));
        } else if (httpMethod === 'POST' && path.includes('/apply-discount')) {
            return await handleApplyDiscount(dynamodb, businessInfo.businessId, JSON.parse(requestBody || '{}'));
        } else if (httpMethod === 'GET' && path.includes('/stats')) {
            return await handleGetDiscountStats(dynamodb, businessInfo.businessId);
        } else {
            return createResponse(404, { success: false, message: 'Endpoint not found' });
        }
    } catch (error) {
        console.error('Error in discount management handler:', error);
        return createResponse(500, { success: false, message: 'Internal server error', error: error.message });
    }
};

// Helper function to get user info from access token or ID token
async function getUserInfoFromToken(cognito, token) {
    try {
        // First try as access token with Cognito GetUser
        try {
            const command = new GetUserCommand({ AccessToken: token });
            const userResponse = await cognito.send(command);
            const email = userResponse.UserAttributes.find(attr => attr.Name === 'email')?.Value;
            const userId = userResponse.UserAttributes.find(attr => attr.Name === 'sub')?.Value;

            console.log('✅ Successfully validated access token');
            return {
                userId,
                email,
                cognitoUserId: userId
            };
        } catch (cognitoError) {
            console.log('⚠️ Access token validation failed, trying ID token decode:', cognitoError.message);

            // If access token fails, try to decode as ID token (phone-only users have no email)
            const decoded = decodeJWT(token);
            if (decoded && decoded.sub) {
                console.log('✅ Successfully decoded ID token');
                return {
                    userId: decoded.sub,
                    email: decoded.email || null,
                    phoneNumber: decoded.phone_number || null,
                    cognitoUserId: decoded.sub
                };
            }
        }

        console.error('❌ Both access token and ID token validation failed');
        return null;
    } catch (error) {
        console.error('Error getting user info from token:', error);
        return null;
    }
}

// Helper function to get business info for user
async function getBusinessInfoForUser(dynamodb, userInfo) {
    const verified=merchantRequestContext.getStore();
    if(verified?.sub!==userInfo?.userId||!verified?.businessId)throw Error('VERIFIED_MERCHANT_SCOPE_REQUIRED');
    return (await dynamodb.send(new GetCommand({TableName:BUSINESSES_TABLE,Key:{businessId:verified.businessId},ConsistentRead:true}))).Item;
}

// The production catalog has verified the owner and branch before entering this scope.
exports.authorizedHandler = async (raw, event) => {
    const actor = merchantRequestContext.getStore();
    if (!actor?.sub || actor.ownerId !== actor.sub || !actor.businessId) {
        return createResponse(403, {success:false, message:'OWNER_REQUIRED'});
    }
    const db = merchantLifecycleClient(raw);
    const {httpMethod:method, path, pathParameters:{discountId} = {}, queryStringParameters:query} = event;
    const branch = actor.businessId;
    if (path === '/discounts') {
        if (query?.view === 'campaigns') return handleMultiBranchCampaign(raw,event);
        if (query?.view === 'budget-movements') return handleSingleOfferMovements(db,event);
        if (query?.view === 'offer-templates') return handleOfferTemplates(db, method, query);
        if (query?.view === 'drafts') return handleOwnerOfferDrafts(db, method, event.body);
        if (method === 'GET') return handleGetDiscounts(db, branch);
        if (method === 'POST') {
            const data = JSON.parse(event.body || '{}');
            if (data.type === 'freeDelivery') return createResponse(409, {success:false, message:'OFFER_DELIVERY_POLICY_REQUIRED'});
            return handleCreateDiscount(db, branch, data);
        }
    }
    if (method === 'POST' && path === '/discounts/validate-discount') {
        return handleValidateDiscount(db, branch, JSON.parse(event.body || '{}'));
    }
    if (discountId) {
        if (method === 'GET') return handleGetDiscount(db, branch, discountId);
        if (!/^[a-f0-9]{64}$/.test(query?.baseRevision ?? '')) {
            return createResponse(409, {success:false, message:'VERSION_OR_STATE_CONFLICT'});
        }
        if (method === 'PUT') {
            const data = JSON.parse(event.body || '{}');
            if (data.action === 'END_GOODS_CAMPAIGN') return handleEndGoodsCampaign(raw, branch, discountId, data);
            if (data.type === 'freeDelivery') return createResponse(409, {success:false, message:'OFFER_DELIVERY_POLICY_REQUIRED'});
            return handleUpdateDiscount(db, branch, discountId, data);
        }
        if (method === 'PATCH') return handleToggleDiscountStatus(db, branch, discountId);
        if (method === 'DELETE') return handleDeleteDiscount(db, branch, discountId);
    }
    return createResponse(404, {success:false, message:'Endpoint not found'});
};

async function handleOfferTemplates(db, method, query) {
    if (method !== 'GET') return createResponse(405, {success: false, code: 'METHOD_NOT_ALLOWED'});
    try {
        const result = await merchantRead(db, merchantRequestContext.getStore(), query, process.env);
        return createResponse(200, {success: true, ...result});
    } catch (error) {
        return createResponse(error.status || 503, {
            success: false, code: error.status ? error.message : 'TEMPLATE_CATALOG_UNAVAILABLE',
        });
    }
}

async function handleOwnerOfferDrafts(db, method, body) {
    if (process.env.ENVIRONMENT === 'production' ||
        process.env.OFFERS_STUDIO_DRAFTS_ENABLED !== 'true') {
        return createResponse(404, { success: false, code: 'OFFER_DRAFTS_UNAVAILABLE' });
    }
    const actor = merchantRequestContext.getStore();
    if (!actor?.sub || !actor.businessId || (actor.ownerId && actor.ownerId !== actor.sub)) {
        return createResponse(403, { success: false, code: 'OWNER_REQUIRED' });
    }
    let request;
    try { request = JSON.parse(body || '{}'); }
    catch (_) { return createResponse(400, { success: false, code: 'INVALID_OFFER_DRAFT' }); }
    try {
        const data = await manageOwnerOfferDrafts(db, actor, method, request, process.env);
        return createResponse(data.conflict ? 409 : 200, { success: !data.conflict, ...data });
    } catch (error) {
        return discountFailure(error, 'تعذر حفظ أو قراءة المسودة.');
    }
}

async function handleMultiBranchCampaign(raw,event) {
    if (process.env.ENVIRONMENT === 'production' ||
        process.env.OFFERS_MULTI_BRANCH_CAMPAIGNS_ENABLED !== 'true' ||
        process.env.OFFERS_GOODS_CAMPAIGN_BUDGET_ENABLED !== 'true') {
        return createResponse(404,{success:false,code:'CAMPAIGN_FEATURE_UNAVAILABLE'});
    }
    const actor=merchantRequestContext.getStore();
    if (!actor?.sub || (actor.ownerId??actor.sub)!==actor.sub ||
        actor.deviceGuards || actor.administrationGuards) {
        return createResponse(403,{success:false,code:'OWNER_REQUIRED'});
    }
    try {
        const {createCampaignService}=require('./multi_branch_campaigns');
        const service=await createCampaignService(raw,actor.sub,actor.businessId);
        if (event.httpMethod==='GET') {
            const menuBranchId=event.queryStringParameters?.menuBranchId;
            return menuBranchId===undefined
                ? createResponse(200,{success:true,campaigns:await service.list()})
                : createResponse(200,{success:true,items:await service.publishedItems(menuBranchId)});
        }
        if (event.httpMethod==='POST') {
            let input;
            try { input=JSON.parse(event.body||'{}'); }
            catch { return createResponse(400,{success:false,code:'INVALID_JSON'}); }
            if (!input||typeof input!=='object'||Array.isArray(input))
                return createResponse(400,{success:false,code:'INVALID_JSON'});
            if (input.action==='READ_BUDGET_MOVEMENTS') {
                const result=await service.movements(input.id,input.branchId,input.from,input.to,input.cursor);
                return createResponse(200,{success:true,...result});
            }
            if (input.action==='PREVIEW_FUNDED_BRANCH') {
                const {terms,funding}=await service.previewTerms(input.id,input.branchId);
                return await previewOwnerOffer(raw,input.branchId,{items:input.items,previewTerms:terms},funding);
            }
            return createResponse(200,{success:true,...await service.act(input)});
        }
        return createResponse(405,{success:false,code:'METHOD_NOT_ALLOWED'});
    } catch (error) {
        return discountFailure(error,'تعذرت إدارة الحملة. حدّث البيانات وأعد المحاولة.');
    }
}

async function handleSingleOfferMovements(db,event) {
    if (process.env.ENVIRONMENT==='production'||process.env.OFFERS_GOODS_CAMPAIGN_BUDGET_ENABLED!=='true')
        return createResponse(404,{success:false,code:'CAMPAIGN_FEATURE_UNAVAILABLE'});
    if (event.httpMethod!=='GET') return createResponse(405,{success:false,code:'METHOD_NOT_ALLOWED'});
    const actor=merchantRequestContext.getStore();
    if (!actor?.sub||!actor.businessId||(actor.ownerId??actor.sub)!==actor.sub||
        actor.deviceGuards||actor.administrationGuards)
        return createResponse(403,{success:false,code:'OWNER_REQUIRED'});
    try {
        const {id:discountId,source,from,to,cursor}=event.queryStringParameters||{};
        const businessId=actor.businessId;
        const validId=value=>typeof value==='string'&&/^[\w-]{1,150}$/.test(value);
        if (!validId(discountId)||!['self','shared'].includes(source))
            return createResponse(400,{success:false,code:'CAMPAIGN_INVALID_MOVEMENT_SCOPE'});
        const get=async (TableName,Key)=>(await db.send(new GetCommand({
            TableName,Key,ConsistentRead:true,
        }))).Item;
        const [offer,branch,accountClosing,branchClosing]=await Promise.all([
            get(DISCOUNTS_TABLE,{discountId}),
            get(BUSINESSES_TABLE,{businessId}),
            get('staging-AccountDeletion',{pk:'ACCOUNT_LIFECYCLE#MERCHANT#'+actor.sub,sk:'META'}),
            get('staging-AccountDeletion',{pk:'BUSINESS_LIFECYCLE#MERCHANT#'+businessId,sk:'META'}),
        ]);
        if (branch?.ownerId!==actor.sub||branch.cognitoUserId!==actor.sub||
            branch.status!=='approved'||branch.isDeleted||branch.deletedAt||
            branch.deletionRequestId||accountClosing||branchClosing)
            return createResponse(403,{success:false,code:'OWNER_REQUIRED'});
        if (offer?.businessId!==businessId)
            return createResponse(404,{success:false,code:'CAMPAIGN_UNAVAILABLE'});
        const {readOfferBudgetMovements}=require('./offer-budget-movements');
        let ledger;
        if (source==='self'&&Number.isSafeInteger(offer.selfBudgetIqd)&&offer.selfBudgetIqd>0) {
            const scope=goodsBudget.selfScope(businessId,discountId);
            const key=goodsBudget.keyFor(scope.policyId);
            const record=await get(sharingLock.TABLE,key);
            if (record) {
                goodsBudget.read(record,scope);
                ledger={table:sharingLock.TABLE,key,record};
            }
        } else if (source==='shared') {
            const binding=await get(sharingLock.TABLE,{
                pk:'BRANCH#'+businessId,sk:'COMMERCIAL_SHARING#MERCHANT#'+discountId,
            });
            if (binding) {
                if (binding.ownerId!==actor.sub||binding.businessId!==businessId||!validId(binding.policyId))
                    return createResponse(409,{success:false,code:'CAMPAIGN_MOVEMENT_PROOF_INVALID'});
                const table='staging-PlatformStaff',key=goodsBudget.keyFor(binding.policyId);
                const record=await get(table,key);
                if (record) {
                    goodsBudget.read(record,{branchId:businessId,campaignId:discountId,
                        policyId:binding.policyId,policyVersion:binding.policyVersion,campaignVersion:record.campaignVersion});
                    ledger={table,key,record};
                }
            }
        }
        return createResponse(200,{success:true,
            ...await readOfferBudgetMovements(db,ledger,businessId,discountId,from,to,cursor)});
    } catch (error) {
        return discountFailure(error,'تعذرت قراءة حركات ميزانية العرض.');
    }
}

// Both views read the same branch index and must never report a partial page as complete.
async function readBusinessDiscounts(dynamodb, businessId) {
    const discounts = [];
    let cursor;
    for (let page = 0; page < 100; page++) {
        const result = await dynamodb.send(new QueryCommand({
            TableName: DISCOUNTS_TABLE,
            IndexName: 'BusinessIdIndex',
            KeyConditionExpression: '#business = :business',
            ExpressionAttributeNames: { '#business': 'businessId' },
            ExpressionAttributeValues: { ':business': businessId },
            Limit: 100,
            ...(cursor ? { ExclusiveStartKey: cursor } : {})
        }));
        discounts.push(...(result.Items || []).filter(row => row.businessId === businessId && row.campaignRevision === undefined));
        cursor = result.LastEvaluatedKey;
        if (!cursor) return discounts;
    }
    throw Object.assign(Error('DISCOUNT_LIST_INCOMPLETE'), { statusCode: 503 });
}

async function sharingView(db,row){
    const lock = await sharingLock.read(db,'MERCHANT',row);
    return {sharingLocked:lock.locked,sharingCanActivate:lock.initiallyInactive&&!row.sharedStopped};
}

async function ownerOfferView(db,row) {
    const sharing = await sharingView(db,row);
    const actor = merchantRequestContext.getStore();
    let fundingState = row.requiresSharedFunding === true ? 'WAITING_FOR_FUNDING' : 'SELF_FUNDED';
    if (sharing.sharingLocked) {
        fundingState = 'SHARING_LINKED';
    } else if (actor?.sub && actor.sub === (actor.ownerId ?? actor.sub) &&
        !actor.deviceGuards && !actor.administrationGuards && actor.businessId === row.businessId) {
        const {Item} = await db.send(new GetCommand({
            TableName:sharingLock.TABLE,
            Key:{pk:'BRANCH#'+row.businessId,sk:'GOODS_FUNDING_PROPOSAL#'+row.discountId},
            ConsistentRead:true,
        }));
        if (Item?.ownerId === actor.sub && Item.businessId === row.businessId &&
            Item.campaignId === row.discountId && ['SUBMITTED','COUNTER_OFFERED'].includes(Item.status)) {
            fundingState = Item.campaignVersion !== row.version ? 'TERMS_CHANGED' :
                Item.status === 'COUNTER_OFFERED' ? 'TERMS_PROPOSED' : 'REQUEST_UNDER_REVIEW';
        }
    }
    return {...row, revision:revision(row), ...sharing, fundingState,
        fundingBudget:await budgetView(db,row,sharing)};
}

async function budgetView(db, row, sharing) {
    if (sharing.sharingLocked) return {state:'UNAVAILABLE'};
    if (row.selfBudgetIqd === undefined) return {state:'NOT_APPLICABLE'};
    try {
        const scope = goodsBudget.selfScope(row.businessId, row.discountId);
        const {Item} = await db.send(new GetCommand({
            TableName:sharingLock.TABLE, Key:goodsBudget.keyFor(scope.policyId), ConsistentRead:true,
        }));
        const {merchant} = goodsBudget.read(Item, scope);
        if (merchant.allocatedIqd !== row.selfBudgetIqd) return {state:'UNAVAILABLE'};
        const state = Item.closedAt ? 'ENDED' : merchant.availableIqd === 0 ? 'EXHAUSTED' : 'AVAILABLE';
        // A closed allocation remains auditable and cannot finance new orders.
        return {state,merchant:{...merchant,availableIqd:Item.closedAt?0:merchant.availableIqd},version:Item.version};
    } catch {
        return {state:'UNAVAILABLE'};
    }
}

async function handleEndGoodsCampaign(raw, businessId, discountId, data) {
    const db = merchantLifecycleClient(raw, {endingCampaignId:discountId});
    try {
        const actor = merchantRequestContext.getStore();
        const revisionToken = actor?.campaignBaseRevision;
        if (process.env.ENVIRONMENT === 'production' || !actor?.sub || actor.businessId !== businessId ||
            (actor.ownerId ?? actor.sub) !== actor.sub || actor.deviceGuards || actor.administrationGuards) {
            return createResponse(403, {success:false, code:'OWNER_FINANCIAL_AUTHORIZATION_REQUIRED'});
        }
        if (!/^[a-f0-9]{64}$/.test(revisionToken ?? '') || !Number.isSafeInteger(data.budgetVersion) ||
            Object.keys(data).sort().join(',') !== 'action,budgetVersion') {
            return createResponse(409, {success:false, code:'VERSION_OR_STATE_CONFLICT'});
        }
        const {Item:row} = await db.send(new GetCommand({
            TableName:DISCOUNTS_TABLE,Key:{discountId},ConsistentRead:true,
        }));
        if (!row || row.businessId !== businessId || !Number.isSafeInteger(row.selfBudgetIqd) || row.selfBudgetIqd <= 0) {
            return createResponse(404, {success:false, code:'CAMPAIGN_UNAVAILABLE'});
        }
        if (row.legalHold || row.retentionHold) {
            return createResponse(409, {success:false,code:'CAMPAIGN_RETENTION_HOLD'});
        }
        const sharing = await sharingLock.read(db, 'MERCHANT', row);
        if (sharing.locked) {
            return createResponse(409, {success:false,code:'SHARED_DISCOUNT_TERMS_LOCKED'});
        }
        const scope = goodsBudget.selfScope(businessId, discountId);
        const key = goodsBudget.keyFor(scope.policyId);
        const {Item:allocation} = await db.send(new GetCommand({TableName:sharingLock.TABLE,Key:key,ConsistentRead:true}));
        const {merchant,platform} = goodsBudget.read(allocation,scope);
        if (merchant.allocatedIqd !== row.selfBudgetIqd || platform.allocatedIqd !== 0 ||
            (row.status === 'ended') !== Boolean(allocation.closedAt)) {
            return createResponse(409, {success:false,code:'GOODS_CAMPAIGN_BUDGET_UNAVAILABLE'});
        }
        if (allocation.closedAt) return createResponse(200, {success:true,replayed:true,discount:row,closure:allocation.closure});
        if (revision(row) !== revisionToken || allocation.version !== data.budgetVersion ||
            allocation.version >= Number.MAX_SAFE_INTEGER) {
            return createResponse(409, {success:false,code:'VERSION_OR_STATE_CONFLICT'});
        }
        const commitmentKey={pk:'BRANCH#'+businessId,sk:'OFFER_SPEND_COMMITMENT#'+discountId};
        const {Item:commitment}=await db.send(new GetCommand({
            TableName:sharingLock.TABLE,Key:commitmentKey,ConsistentRead:true,
        }));
        const operations=[];
        let closedDelegation;
        if (commitment) {
            if (commitment.ownerId !== actor.sub || commitment.branchId !== businessId ||
                commitment.campaignId !== discountId || commitment.amountIqd !== row.selfBudgetIqd ||
                typeof commitment.subjectId !== 'string') {
                return createResponse(409, {success:false,code:'GOODS_CAMPAIGN_BUDGET_UNAVAILABLE'});
            }
            closedDelegation={ownerId:actor.sub,subjectId:commitment.subjectId};
            if (merchant.availableIqd>0) {
                const {Item:grant}=await db.send(new GetCommand(goodsBudget.delegationRead(
                    sharingLock.TABLE,actor.sub,commitment.subjectId)));
                operations.push(goodsBudget.releaseDelegation(sharingLock.TABLE,
                    grant,actor.sub,commitment.subjectId,merchant.availableIqd));
            }
        }
        operations.push({ConditionCheck:{TableName:sharingLock.TABLE,Key:commitmentKey,
            ConditionExpression:commitment?'ownerId=:owner AND subjectId=:subject AND amountIqd=:amount':'attribute_not_exists(pk)',
            ...(commitment?{ExpressionAttributeValues:{':owner':commitment.ownerId,':subject':commitment.subjectId,':amount':commitment.amountIqd}}:{})}});
        const closedAt = new Date().toISOString();
        const closure = {unspentIqd:merchant.availableIqd,reservedIqd:merchant.reservedIqd,
            delegationReleasedIqd:commitment?merchant.availableIqd:0};
        const endFence=fence(row,'ending');
        operations.push({Update:{TableName:DISCOUNTS_TABLE,Key:{discountId},...endFence,
            UpdateExpression:'SET #status=:ended, updated_at=:at',
            ExpressionAttributeNames:{...endFence.ExpressionAttributeNames,'#status':'status'},
            ExpressionAttributeValues:{...endFence.ExpressionAttributeValues,':ended':'ended',':at':closedAt}}},
        {Put:{TableName:sharingLock.TABLE,Item:{...allocation,version:allocation.version+1,closedAt,closure,
            ...(closedDelegation?{closedDelegation}:{})},
            ConditionExpression:'#v=:v AND attribute_not_exists(closedAt)',
            ExpressionAttributeNames:{'#v':'version'},ExpressionAttributeValues:{':v':allocation.version}}});
        await db.send(new TransactWriteCommand({TransactItems:operations}));
        return createResponse(200, {success:true,discount:{...row,status:'ended'},closure});
    } catch (error) {
        return discountFailure(error,'تعذّر إنهاء الحملة. اعرض الرصيد الحالي قبل المحاولة مرة أخرى.');
    }
}

// GET /discounts - Get all discounts for a business
async function handleGetDiscounts(dynamodb, businessId) {
    try {
        const discounts = await readBusinessDiscounts(dynamodb, businessId);

        const views = [];
        for (let offset = 0; offset < discounts.length; offset += 12) {
            views.push(...await Promise.all(discounts.slice(offset, offset + 12)
                .map(row => ownerOfferView(dynamodb,row))));
        }
        return createResponse(200, {
            success: true,
            discounts: views,
            count: discounts.length
        });
    } catch (error) {
        console.error('Error getting discounts:', error);
        return createResponse(error.statusCode || 500, { success: false, message: 'Failed to retrieve discounts', error: error.message });
    }
}

function mealBundleReview(businessId, terms, priced, plan) {
    const menu = priced.conditions.find(({ConditionCheck}) => ConditionCheck.Key.sk === 'MENU_VERSION#ACTIVE');
    return digest({businessId, terms, menuVersion:menu.ConditionCheck.ExpressionAttributeValues[':version'],
        amount:plan.amount, weights:plan.weights});
}

async function priceBundleChoices(db, businessId, terms) {
    const catalog = require('../shared/branch-product-pricing');
    const items = terms.components.flatMap(({productId, quantity, alternatives = []}) =>
        [{productId, quantity}, ...alternatives.map(option => ({productId:option.productId, quantity}))]);
    const priced = await catalog.createStagingOrderGoodsPricing({db}).price({branchId:businessId, items});
    if (terms.components.some(component => component.alternatives?.length)) {
        const exposure = catalog.mealBundleExposure(priced, terms);
        const menu = priced.conditions.find(({ConditionCheck}) => ConditionCheck.Key.sk === 'MENU_VERSION#ACTIVE');
        const review = digest({businessId, terms, menuVersion:menu.ConditionCheck.ExpressionAttributeValues[':version'],
            prices:exposure.prices});
        return {conditions:priced.conditions, amount:exposure.maximumSavingMinor, review};
    }
    const plan = catalog.planMealBundle(priced, terms);
    if (!plan.amount) throw Object.assign(Error('OFFER_NO_SAVINGS'), {status:409});
    return {conditions:priced.conditions, amount:plan.amount, review:mealBundleReview(businessId, terms, priced, plan)};
}

// POST /discounts - Create a new discount
async function handleCreateDiscount(dynamodb, businessId, discountData) {
    try {
        if (discountData.mealBundle !== undefined && (process.env.ENVIRONMENT !== 'staging' ||
            process.env.OFFERS_MEAL_BUNDLE_ENABLED !== 'true'))
            return createResponse(409, {success: false, message: 'OFFER_MEAL_BUNDLE_PREVIEW_ONLY'});
        const mealBundle = discountData.mealBundle === undefined ? null :
            require('../shared/branch-product-pricing').mealBundleTerms(discountData.mealBundle);
        if (discountData.gift !== undefined && (
            process.env.ENVIRONMENT !== 'staging' ||
            process.env.OFFERS_MERCHANT_GIFT_ENABLED !== 'true'
        ))
            return createResponse(409, {success: false, message: 'OFFER_GIFT_PREVIEW_ONLY'});
        const gift = discountData.gift === undefined ? null : giftTerms(discountData.gift);
        const buyGet = discountData.buyGet;
        if (buyGet !== undefined && (
            process.env.ENVIRONMENT !== 'staging' ||
            process.env.OFFERS_BUY_GET_ENABLED !== 'true'
        )) {
            return createResponse(409, {success: false, message: 'OFFER_BUY_GET_UNAVAILABLE'});
        }
        const privateCode = discountData.privateCode === undefined
            ? undefined : normalizePrivateOfferCode(discountData.privateCode);
        if (privateCode !== undefined) {
            const actor = merchantRequestContext.getStore();
            if (!actor?.sub || actor.sub !== actor.ownerId || actor.businessId !== businessId)
                return createResponse(403,{success:false,message:'OWNER_REQUIRED'});
            if (process.env.ENVIRONMENT === 'production' || process.env.OFFERS_PRIVATE_CODES_ENABLED !== 'true')
                throw Object.assign(Error('OFFER_CODES_UNAVAILABLE'),{status:409});
        }
        validateUsageTerms(discountData);
        const weeklySchedule = weeklyTerms(discountData);
        const firstOrderAtOrganization = firstOrderTerms(discountData);
        const audience = audienceTerms(discountData);
        const geography = await regionTerms(dynamodb, discountData);
        // Validate required fields
        const requiredFields = ['title', 'type', 'value', 'validFrom', 'validTo'];
        for (const field of requiredFields) {
            // Special handling for 'value' field to allow 0
            if (field === 'value') {
                if (discountData[field] === undefined || discountData[field] === null || discountData[field] === '') {
                    return createResponse(400, {
                        success: false,
                        message: `Missing required field: ${field}`
                    });
                }
            } else {
                if (!discountData[field]) {
                    return createResponse(400, {
                        success: false,
                        message: `Missing required field: ${field}`
                    });
                }
            }
        }

        // Validate discount type
        const validTypes = ['percentage', 'fixedAmount', 'freeDelivery'];
        if (!validTypes.includes(discountData.type)) {
            return createResponse(400, {
                success: false,
                message: 'Invalid discount type'
            });
        }

        // Validate value ranges (server-side, UI presets are cosmetic)
        const numValue = parseFloat(discountData.value);
        if (isNaN(numValue) || numValue < 0) {
            return createResponse(400, {
                success: false,
                message: 'Discount value must be a non-negative number'
            });
        }
        if (discountData.type === 'percentage' && (numValue <= 0 || numValue > 100)) {
            return createResponse(400, {
                success: false,
                message: 'Percentage discount must be between 1 and 100'
            });
        }
        if (discountData.type === 'fixedAmount' && numValue <= 0) {
            return createResponse(400, {
                success: false,
                message: 'Fixed amount discount must be greater than 0'
            });
        }

        // Validate applicability
        const validApplicability = ['allItems', 'specificItems', 'specificCategories', 'minimumOrder'];
        if (discountData.applicability && !validApplicability.includes(discountData.applicability)) {
            return createResponse(400, {
                success: false,
                message: 'Invalid discount applicability'
            });
        }

        // Validate Buy X Get Y specific fields
        if (discountData.type === 'buyXGetY' || discountData.type === 'conditional') {
            const conditionalParams = discountData.conditionalParameters || {};
            if (!conditionalParams.buyItemId || !conditionalParams.getItemId ||
                !conditionalParams.buyQuantity || !conditionalParams.getQuantity) {
                return createResponse(400, {
                    success: false,
                    message: 'Missing required fields for Buy X Get Y discount'
                });
            }
        }

        const requestId = discountData.clientRequestId;
        if (requestId !== undefined && (typeof requestId !== 'string' ||
            !/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(requestId))) {
            return createResponse(400, {success: false, message: 'INVALID_CREATE_REQUEST'});
        }
        const selfBudgetIqd = discountData.selfBudgetIqd;
        const requiresSharedFunding = discountData.requiresSharedFunding === true;
        if ((discountData.requiresSharedFunding !== undefined && typeof discountData.requiresSharedFunding !== 'boolean') ||
            (requiresSharedFunding && (selfBudgetIqd != null || discountData.type === 'freeDelivery'))) {
            return createResponse(400, {success:false, message:'INVALID_GOODS_CAMPAIGN_BUDGET'});
        }
        if (selfBudgetIqd != null) {
            if (!requestId || !Number.isSafeInteger(selfBudgetIqd) || selfBudgetIqd <= 0 ||
                discountData.type === 'freeDelivery') {
                return createResponse(400, {success:false, message:'INVALID_GOODS_CAMPAIGN_BUDGET'});
            }
        }
        const unitDiscount = discountData.unitDiscount;
        if (unitDiscount != null && (process.env.ENVIRONMENT === 'production' ||
            (!selfBudgetIqd && !requiresSharedFunding) ||
            (requiresSharedFunding && (!requestId || !Number.isSafeInteger(discountData.usageLimit) ||
                discountData.usageLimit < 1)))) {
            return createResponse(400, {success:false, message:'INVALID_UNIT_DISCOUNT_TERMS'});
        }
        if ((gift || mealBundle) && (!privateCode || !selfBudgetIqd || requiresSharedFunding || buyGet !== undefined || (gift && mealBundle) ||
            discountData.type !== 'fixedAmount' || Number(discountData.value) !== 1 ||
            (discountData.applicability ?? 'allItems') !== 'allItems' ||
            (discountData.calculationMode ?? 'order') !== 'order' || discountData.maxDiscountAmount != null ||
            (discountData.minimumOrderAmount != null && Number(discountData.minimumOrderAmount) !== 0) ||
            discountData.applicableItemIds?.length || discountData.applicableCategoryIds?.length)) {
            return createResponse(400, {success: false, message: mealBundle ? 'INVALID_MEAL_BUNDLE_TERMS' : 'INVALID_GIFT_TERMS'});
        }
        if (buyGet !== undefined) {
            if (!privateCode || !selfBudgetIqd || requiresSharedFunding ||
                !buyGet || buyGet.version !== 1 || buyGet.buyQuantity !== 2 ||
                buyGet.freeQuantity !== 1 || !Number.isSafeInteger(buyGet.maxGroups) ||
                buyGet.maxGroups < 1 || buyGet.maxGroups > 333 ||
                typeof buyGet.productId !== 'string' || buyGet.lineId !== buyGet.productId ||
                discountData.type !== 'fixedAmount' || discountData.applicability !== 'specificItems' ||
                discountData.calculationMode === 'perItem' || discountData.maxDiscountAmount != null ||
                !Array.isArray(discountData.applicableItemIds) ||
                discountData.applicableItemIds.length !== 1 ||
                discountData.applicableItemIds[0] !== buyGet.productId) {
                return createResponse(400, {success: false, message: 'INVALID_BUY_GET_TERMS'});
            }
        }
        const discountId = requestId ? digest(['OWNER_OFFER_CREATE', businessId, requestId]) : randomUUID();
        const now = new Date().toISOString();
        const templateRef = parseTemplateRef(discountData.templateRef);
        const discount = {
            ...(templateRef ? {templateRef} : {}),
            businessId: businessId,
            discountId: discountId,
            id: discountId, // For frontend compatibility
            title: discountData.title,
            ...(privateCode !== undefined ? {privateCode} : {}),
            ...(gift ? {gift} : {}),
            ...(mealBundle ? {mealBundle} : {}),
            ...(buyGet !== undefined ? {buyGet: {
                version: 1, productId: buyGet.productId, lineId: buyGet.lineId,
                buyQuantity: 2, freeQuantity: 1, maxGroups: buyGet.maxGroups,
            }} : {}),
            description: discountData.description || '',
            type: discountData.type,
            value: parseFloat(discountData.value),
            calculationMode: discountData.calculationMode || 'order',
            applicability: discountData.applicability || 'allItems',
            applicable_item_ids: discountData.applicableItemIds || [],
            applicable_category_ids: discountData.applicableCategoryIds || [],
            minimum_order_amount: parseFloat(discountData.minimumOrderAmount || 0),
            valid_from: discountData.validFrom,
            valid_to: discountData.validTo,
            ...Object.fromEntries(Object.entries(geography).filter(([,ids])=>ids.length)),
            ...(weeklySchedule?.length ? {weeklySchedule} : {}),
            ...(audience && audience !== 'all' ? {merchantAudience:audience} : {}),
            ...(firstOrderAtOrganization ? {firstOrderOnly:true, firstOrderScope:'organization'} : {}),
            usage_limit: discountData.usageLimit ?? null,
            perCustomerLimit: discountData.perCustomerLimit ?? null,
            singleUse: discountData.perCustomerLimit === 1,
            maxDiscountAmount: discountData.maxDiscountAmount ?? null,
            ...(unitDiscount != null ? {unitDiscount} : {}),
            usage_count: 0,
            status: requiresSharedFunding ? 'inactive' : discountData.status || 'active',
            conditional_rule: discountData.conditionalRule || null,
            conditional_parameters: discountData.conditionalParameters || {},
            imageUrl: discountData.imageUrl || null,
            ...(selfBudgetIqd != null ? {selfBudgetIqd} : {}),
            ...(requiresSharedFunding ? {requiresSharedFunding:true} : {}),
            created_at: now,
            updated_at: now
        };

        if (!supportsMerchantAudience(discount))
            return createResponse(400,{success:false,message:'INVALID_OFFER_AUDIENCE'});
        if(!supported(discount)||!discountEngine.validShape(discountEngine.normalizeDiscount(discount),Number.MAX_SAFE_INTEGER)) return createResponse(400,{success:false,message:'INVALID_DISCOUNT_TERMS'});
        if (requestId) {
            const {created_at, updated_at, ...initialContent} = discount;
            discount.createRequestFingerprint = digest(initialContent);
        }
        const params = {
            TableName: DISCOUNTS_TABLE,
            Item: discount,
            ...(requestId ? {ConditionExpression: 'attribute_not_exists(discountId)'} : {}),
        };
        const previous = async () => (await dynamodb.send(new GetCommand({
            TableName: DISCOUNTS_TABLE, Key: {discountId}, ConsistentRead: true,
        }))).Item;
        const replay = existing => existing.businessId !== businessId || removed(existing) ||
            existing.createRequestFingerprint !== discount.createRequestFingerprint
            ? createResponse(409, {success: false, message: 'OFFER_CREATE_REQUEST_CONFLICT'})
            : createResponse(201, {
                success: true, discount: {...existing, revision: revision(existing)},
            });
        if (requestId) {
            const existing = await previous();
            if (existing) return replay(existing);
        }
        // Replays return the saved offer. Only new publications depend on the current menu.
        const template = templateRef && await verifyTemplateWrite(
            dynamodb, merchantRequestContext.getStore(), templateRef, discount, process.env,
        );
        if (template) {
            discount.templateSnapshot = template.snapshot;
            if (discount.status === 'active') discount.templatePublishedAt = now;
        }
        const menuConditions = [];
        if (gift) menuConditions.push(...await validatePublishedGift(dynamodb, businessId, gift, selfBudgetIqd));
        if (mealBundle) {
            const check = await priceBundleChoices(dynamodb, businessId, mealBundle);
            if (discountData.mealBundleReview !== check.review)
                throw Object.assign(Error('OFFER_MEAL_BUNDLE_REVIEW_CHANGED'), {status:409});
            if (check.amount > selfBudgetIqd * 1000) {
                throw Object.assign(Error('INVALID_GOODS_CAMPAIGN_BUDGET'), {status:400});
            }
            menuConditions.push(...check.conditions);
        }
        if (buyGet !== undefined) {
            menuConditions.push(...await validatePublishedBuyGet(dynamodb, businessId, buyGet, selfBudgetIqd));
        }
        const codeClaim = privateCode === undefined ? null : await merchantCodeClaim(dynamodb, privateCode, discountId);
        const operations = [...(template ? [template.condition] : []), {Put:params}, ...(codeClaim ? [codeClaim] : []), ...menuConditions];
        try {
            if (selfBudgetIqd != null) {
                if (process.env.ENVIRONMENT === 'production' || process.env.OFFERS_GOODS_CAMPAIGN_BUDGET_ENABLED !== 'true') {
                    return createResponse(409, {success:false, message:'GOODS_CAMPAIGN_BUDGET_UNAVAILABLE'});
                }
                const scope = goodsBudget.selfScope(businessId, discountId);
                const budget = goodsBudget.initialize({
                    ...scope, id:scope.policyId, version:scope.policyVersion,
                }, {merchantIqd:selfBudgetIqd, platformIqd:0}, now);
                await dynamodb.send(new TransactWriteCommand({TransactItems:[
                    ...operations,
                    {Put:{TableName:sharingLock.TABLE, Item:budget, ConditionExpression:'attribute_not_exists(pk)'}},
                ]}));
            } else if (codeClaim || template) {
                await dynamodb.send(new TransactWriteCommand({TransactItems:operations}));
            } else {
                await dynamodb.send(new PutCommand(params));
            }
        } catch (error) {
            if (requestId && ['TransactionCanceledException', 'ConditionalCheckFailedException'].includes(error.name)) {
                const existing = await previous();
                if (existing) return replay(existing);
            }
            if (template && error.CancellationReasons?.[0]?.Code === 'ConditionalCheckFailed') {
                throw Object.assign(Error('TEMPLATE_VERSION_CHANGED'), {status:409});
            }
            if (codeClaim && error.name === 'TransactionCanceledException' &&
                await merchantCodeConflict(dynamodb, codeClaim)) {
                throw Object.assign(Error('OFFER_CODE_IN_USE'), {status:409});
            }
            throw error;
        }

        return createResponse(201, {
            success: true,
            message: 'Discount created successfully',
            discount: {...discount,version:1,revision:revision({...discount,version:1})}
        });
    } catch (error) {
        console.error('Error creating discount:', error);
        if (discountData.mealBundle !== undefined && error.statusCode === 409)
            return createResponse(409, {success:false, message:error.message});
        if (discountData.mealBundle !== undefined && ['GOODS_UNAVAILABLE','INVALID_GOODS_SELECTION',
            'GOODS_PRICING_UNSUPPORTED'].includes(error.code))
            return createResponse(409, {success:false, message:error.code});
        return discountFailure(error, 'Failed to create discount');
    }
}

// GET /discounts/{discountId} - Get a specific discount
async function handleGetDiscount(dynamodb, businessId, discountId) {
    try {
        const params = {
            TableName: DISCOUNTS_TABLE,
            ConsistentRead: true,
            Key: {
                discountId: discountId
            }
        };

        const result = await dynamodb.send(new GetCommand(params));

        if (!result.Item || result.Item.campaignRevision !== undefined) {
            return createResponse(404, { success: false, message: 'Discount not found' });
        }

        // Check if the discount belongs to the business
        if (result.Item.businessId !== businessId) {
            return createResponse(403, { success: false, message: 'Access denied to this discount' });
        }

        return createResponse(200, {
            success: true,
            discount: await ownerOfferView(dynamodb,result.Item)
        });
    } catch (error) {
        console.error('Error getting discount:', error);
        return createResponse(500, { success: false, message: 'Failed to retrieve discount' });
    }
}

async function updateBuyGet(db, businessId, discountId, data) {
    const actor = merchantRequestContext.getStore();
    if (process.env.ENVIRONMENT !== 'staging' || process.env.OFFERS_BUY_GET_ENABLED !== 'true' ||
        !actor?.sub || actor.sub !== (actor.ownerId ?? actor.sub) || actor.businessId !== businessId ||
        actor.administrationGuards || actor.deviceGuards) {
        return createResponse(409, {success:false, message:'OFFER_BUY_GET_UNAVAILABLE'});
    }
    const {buyGet, title} = data;
    if (Object.keys(data).sort().join(',') !== 'buyGet,title' || typeof title !== 'string' ||
        !title.trim() || title.length > 200 || !buyGet ||
        Object.keys(buyGet).sort().join(',') !== 'buyQuantity,freeQuantity,lineId,maxGroups,productId,version' ||
        buyGet.version !== 1 || buyGet.buyQuantity !== 2 || buyGet.freeQuantity !== 1 ||
        !Number.isSafeInteger(buyGet.maxGroups) || buyGet.maxGroups < 1 || buyGet.maxGroups > 333 ||
        typeof buyGet.productId !== 'string' || buyGet.lineId !== buyGet.productId) {
        return createResponse(400, {success:false, message:'INVALID_BUY_GET_TERMS'});
    }
    const key = {discountId};
    const read = async () => (await db.send(new GetCommand({
        TableName:DISCOUNTS_TABLE, Key:key, ConsistentRead:true,
    }))).Item;
    const row = await read();
    if (!row || row.businessId !== businessId || removed(row) || !row.buyGet ||
        !row.privateCode || !Number.isSafeInteger(row.selfBudgetIqd) || row.selfBudgetIqd < 1 ||
        row.requiresSharedFunding || row.campaignGroupId || row.fundingPolicyId || row.status === 'ended') {
        return createResponse(409, {success:false, message:'OFFER_BUY_GET_UNAVAILABLE'});
    }
    if (row.templateRef) return createResponse(409, {success:false, message:'TEMPLATE_TERMS_LOCKED'});
    if (revision(row) !== actor.campaignBaseRevision) {
        return createResponse(409, {success:false, message:'VERSION_OR_STATE_CONFLICT'});
    }
    const scope = goodsBudget.selfScope(businessId, discountId);
    const budgetKey = goodsBudget.keyFor(scope.policyId);
    const {Item:allocation} = await db.send(new GetCommand({
        TableName:sharingLock.TABLE, Key:budgetKey, ConsistentRead:true,
    }));
    const {merchant,platform} = goodsBudget.read(allocation,scope);
    if (allocation.closedAt || merchant.allocatedIqd !== row.selfBudgetIqd || platform.allocatedIqd !== 0) {
        return createResponse(409, {success:false, message:'GOODS_CAMPAIGN_BUDGET_UNAVAILABLE'});
    }
    const conditions = await validatePublishedBuyGet(db,businessId,buyGet,merchant.allocatedIqd);
    const original = fence(row,'buyGet');
    await db.send(new TransactWriteCommand({TransactItems:[
        {Update:{TableName:DISCOUNTS_TABLE,Key:key,...original,
            UpdateExpression:'SET #title=:title, buyGet=:buyGet, applicable_item_ids=:items, updated_at=:at',
            ExpressionAttributeNames:{...original.ExpressionAttributeNames,'#title':'title'},
            ExpressionAttributeValues:{...original.ExpressionAttributeValues,':title':title.trim(),
                ':buyGet':buyGet,':items':[buyGet.productId],':at':new Date().toISOString()}}},
        ...conditions,
        {ConditionCheck:{TableName:sharingLock.TABLE,Key:budgetKey,
            ConditionExpression:'#v=:v AND attribute_not_exists(closedAt)',
            ExpressionAttributeNames:{'#v':'version'},ExpressionAttributeValues:{':v':allocation.version}}},
    ]}));
    return createResponse(200, {success:true, discount:await ownerOfferView(db,await read())});
}

// PUT /discounts/{discountId} - Update a discount
async function handleUpdateDiscount(dynamodb, businessId, discountId, updateData) {
    try {
        if (updateData?.templateRef !== undefined || updateData?.templateSnapshot !== undefined)
            return createResponse(409, {success:false, message:'TEMPLATE_TERMS_LOCKED'});
        if (updateData?.unitDiscount !== undefined)
            return createResponse(409, {success:false, message:'OFFER_UNIT_DISCOUNT_TERMS_LOCKED'});
        if (updateData?.mealBundle !== undefined)
            return createResponse(409, {success: false, message: 'OFFER_MEAL_BUNDLE_PREVIEW_ONLY'});
        if (updateData?.gift !== undefined)
            return createResponse(409, {success: false, message: 'OFFER_GIFT_PREVIEW_ONLY'});
        if (updateData?.buyGet !== undefined) return await updateBuyGet(dynamodb,businessId,discountId,updateData);
        validateUsageTerms(updateData);
        const weeklySchedule = weeklyTerms(updateData);
        const firstOrderAtOrganization = firstOrderTerms(updateData);
        const audience = audienceTerms(updateData);
        // First, verify the discount exists and belongs to the user's business
        const existingDiscount = await handleGetDiscount(dynamodb, businessId, discountId);
        if (existingDiscount.statusCode !== 200) {
            return existingDiscount;
        }

        const current = JSON.parse(existingDiscount.body).discount;
        if (current?.templateRef) return createResponse(409, {success:false, message:'TEMPLATE_TERMS_LOCKED'});
        if (current?.unitDiscount != null)
            return createResponse(409, {success:false, message:'OFFER_UNIT_DISCOUNT_TERMS_LOCKED'});
        if (current?.mealBundle !== undefined)
            return createResponse(409, {success: false, message: 'OFFER_MEAL_BUNDLE_TERMS_LOCKED'});
        if (current?.gift !== undefined) {
            return createResponse(409, {success: false, message: 'OFFER_GIFT_TERMS_LOCKED'});
        }
        if (current?.buyGet !== undefined) {
            return createResponse(409, {success: false, message: 'OFFER_BUY_GET_UNAVAILABLE'});
        }

        // Use expression attribute names for every field: bare names like
        // "status" (and potentially "type"/"value") collide with DynamoDB
        // reserved keywords and make every update fail with a
        // ValidationException.
        let updateExpression = 'SET #updated_at = :timestamp';
        const expressionAttributeNames = {
            '#updated_at': 'updated_at'
        };
        const expressionAttributeValues = {
            ':timestamp': new Date().toISOString()
        };
        for(const field of ['perCustomerLimit','maxDiscountAmount','calculationMode'])if(updateData[field]!==undefined){expressionAttributeNames['#'+field]=field;expressionAttributeValues[':'+field]=updateData[field];updateExpression+=', #'+field+' = :'+field;}
        if(updateData.perCustomerLimit!==undefined){expressionAttributeNames['#singleUse']='singleUse';expressionAttributeValues[':singleUse']=updateData.perCustomerLimit===1;updateExpression+=', #singleUse = :singleUse';}
        const validTypes = ['percentage', 'fixedAmount', 'freeDelivery'];
        const effectiveType = updateData.type !== undefined
            ? updateData.type
            : JSON.parse(existingDiscount.body).discount?.type;
        if (updateData.type !== undefined && !validTypes.includes(updateData.type)) {
            return createResponse(400, {
                success: false,
                message: 'Invalid discount type'
            });
        }
        if (updateData.value !== undefined) {
            const numValue = parseFloat(updateData.value);
            if (isNaN(numValue) || numValue < 0) {
                return createResponse(400, {
                    success: false,
                    message: 'Discount value must be a non-negative number'
                });
            }
            if (effectiveType === 'percentage' && (numValue <= 0 || numValue > 100)) {
                return createResponse(400, {
                    success: false,
                    message: 'Percentage discount must be between 1 and 100'
                });
            }
            if (effectiveType === 'fixedAmount' && numValue <= 0) {
                return createResponse(400, {
                    success: false,
                    message: 'Fixed amount discount must be greater than 0'
                });
            }
        }

        if (updateData.title !== undefined) {
            updateExpression += ', #title = :title';
            expressionAttributeNames['#title'] = 'title';
            expressionAttributeValues[':title'] = updateData.title;
        }
        if (updateData.description !== undefined) {
            updateExpression += ', #description = :description';
            expressionAttributeNames['#description'] = 'description';
            expressionAttributeValues[':description'] = updateData.description;
        }
        if (updateData.value !== undefined) {
            updateExpression += ', #value = :value';
            expressionAttributeNames['#value'] = 'value';
            expressionAttributeValues[':value'] = parseFloat(updateData.value);
        }
        if (updateData.type !== undefined) {
            updateExpression += ', #type = :type';
            expressionAttributeNames['#type'] = 'type';
            expressionAttributeValues[':type'] = updateData.type;
        }
        if (updateData.applicability !== undefined) {
            updateExpression += ', #applicability = :applicability';
            expressionAttributeNames['#applicability'] = 'applicability';
            expressionAttributeValues[':applicability'] = updateData.applicability;
        }
        if (updateData.applicableItemIds !== undefined) {
            updateExpression += ', #applicable_item_ids = :applicable_item_ids';
            expressionAttributeNames['#applicable_item_ids'] = 'applicable_item_ids';
            expressionAttributeValues[':applicable_item_ids'] = updateData.applicableItemIds;
        }
        if (updateData.applicableCategoryIds !== undefined) {
            updateExpression += ', #applicable_category_ids = :applicable_category_ids';
            expressionAttributeNames['#applicable_category_ids'] = 'applicable_category_ids';
            expressionAttributeValues[':applicable_category_ids'] = updateData.applicableCategoryIds;
        }
        if (updateData.minimumOrderAmount !== undefined) {
            updateExpression += ', #minimum_order_amount = :minimum_order_amount';
            expressionAttributeNames['#minimum_order_amount'] = 'minimum_order_amount';
            expressionAttributeValues[':minimum_order_amount'] = parseFloat(updateData.minimumOrderAmount);
        }
        if (updateData.validFrom !== undefined) {
            updateExpression += ', #valid_from = :valid_from';
            expressionAttributeNames['#valid_from'] = 'valid_from';
            expressionAttributeValues[':valid_from'] = updateData.validFrom;
        }
        if (updateData.validTo !== undefined) {
            updateExpression += ', #valid_to = :valid_to';
            expressionAttributeNames['#valid_to'] = 'valid_to';
            expressionAttributeValues[':valid_to'] = updateData.validTo;
        }
        if (updateData.usageLimit !== undefined) {
            updateExpression += ', #usage_limit = :usage_limit';
            expressionAttributeNames['#usage_limit'] = 'usage_limit';
            expressionAttributeValues[':usage_limit'] = updateData.usageLimit;
        }
        // Older editors send a default status when saving. Only the status command
        // may transition an existing offer.
        if (updateData.conditionalRule !== undefined) {
            updateExpression += ', #conditional_rule = :conditional_rule';
            expressionAttributeNames['#conditional_rule'] = 'conditional_rule';
            expressionAttributeValues[':conditional_rule'] = updateData.conditionalRule;
        }
        if (updateData.conditionalParameters !== undefined) {
            updateExpression += ', #conditional_parameters = :conditional_parameters';
            expressionAttributeNames['#conditional_parameters'] = 'conditional_parameters';
            expressionAttributeValues[':conditional_parameters'] = updateData.conditionalParameters;
        }
        if (updateData.imageUrl !== undefined) {
            updateExpression += ', #imageUrl = :imageUrl';
            expressionAttributeNames['#imageUrl'] = 'imageUrl';
            expressionAttributeValues[':imageUrl'] = updateData.imageUrl;
        }

        const {revision:_revision,sharingLocked:_sharingLocked,sharingCanActivate:_sharingCanActivate,fundingState:_fundingState,fundingBudget:_fundingBudget,...old}=JSON.parse(existingDiscount.body).discount;
        const fieldMap={minimumOrderAmount:'minimum_order_amount',validFrom:'valid_from',validTo:'valid_to',usageLimit:'usage_limit',applicableItemIds:'applicable_item_ids',applicableCategoryIds:'applicable_category_ids',conditionalRule:'conditional_rule',conditionalParameters:'conditional_parameters'};
        const patch=Object.fromEntries(Object.entries(updateData).filter(([key])=>['title','description','type','value','calculationMode','applicability',...Object.keys(fieldMap),'imageUrl','perCustomerLimit','maxDiscountAmount'].includes(key)).map(([key,value])=>[fieldMap[key]||key,value]));
        const hadOrganizationAudience = old.firstOrderScope === 'organization' && old.firstOrderOnly === true;
        if (firstOrderAtOrganization !== undefined && firstOrderAtOrganization !== hadOrganizationAudience) {
            if (_sharingLocked) return createResponse(409,{success:false,message:'DISCOUNT_FUNDING_LOCKED'});
            if (firstOrderAtOrganization) {
                patch.firstOrderOnly = true;
                patch.firstOrderScope = 'organization';
                expressionAttributeNames['#firstOrderOnly'] = 'firstOrderOnly';
                expressionAttributeNames['#firstOrderScope'] = 'firstOrderScope';
                expressionAttributeValues[':firstOrderOnly'] = true;
                expressionAttributeValues[':firstOrderScope'] = 'organization';
                updateExpression += ', #firstOrderOnly = :firstOrderOnly, #firstOrderScope = :firstOrderScope';
            } else {
                expressionAttributeNames['#firstOrderOnly'] = 'firstOrderOnly';
                expressionAttributeNames['#firstOrderScope'] = 'firstOrderScope';
                patch.firstOrderOnly = undefined;
                patch.firstOrderScope = undefined;
            }
        }
        if (weeklySchedule !== undefined &&
            JSON.stringify(weeklySchedule) !== JSON.stringify(old.weeklySchedule || [])) {
            if (_sharingLocked) {
                return createResponse(409,{success:false,message:'DISCOUNT_FUNDING_LOCKED'});
            }
            expressionAttributeNames['#weeklySchedule'] = 'weeklySchedule';
            if (weeklySchedule.length) {
                patch.weeklySchedule = weeklySchedule;
                updateExpression += ', #weeklySchedule = :weeklySchedule';
                expressionAttributeValues[':weeklySchedule'] = weeklySchedule;
            } else {
                patch.weeklySchedule = undefined;
            }
        }
        if(updateData.perCustomerLimit!==undefined)patch.singleUse=updateData.perCustomerLimit===1;
        if (audience !== undefined && audience !== (old.merchantAudience || 'all')) {
            if (_sharingLocked) return createResponse(409,{success:false,message:'DISCOUNT_FUNDING_LOCKED'});
            expressionAttributeNames['#merchantAudience'] = 'merchantAudience';
            patch.merchantAudience = audience === 'all' ? undefined : audience;
            if (patch.merchantAudience !== undefined) {
                updateExpression += ', #merchantAudience = :merchantAudience';
                expressionAttributeValues[':merchantAudience'] = audience;
            }
        }
        const changes = Object.fromEntries(['targetRegionIds','excludedRegionIds']
            .filter(key => updateData[key] !== undefined &&
                JSON.stringify(updateData[key]) !== JSON.stringify(old[key] || []))
            .map(key => [key, updateData[key]]));
        if (_sharingLocked && Object.keys(changes).length)
            return createResponse(409,{success:false,message:'DISCOUNT_FUNDING_LOCKED'});
        for (const [key, ids] of Object.entries(await regionTerms(dynamodb, changes))) {
            patch[key] = ids;
            expressionAttributeNames['#'+key] = key;
            expressionAttributeValues[':'+key] = ids;
            updateExpression += ', #'+key+' = :'+key;
        }
        const removedFields = Object.keys(patch).filter(key => patch[key] === undefined);
        if (removedFields.length) updateExpression += ' REMOVE ' + removedFields.map(key => '#' + key).join(', ');
        const next=patchTerms(old,patch,'merchant');
        if (!supportsMerchantAudience(next))
            return createResponse(400,{success:false,message:'INVALID_OFFER_AUDIENCE'});
        if(!supported(next)||!discountEngine.validShape(discountEngine.normalizeDiscount(next),Number.MAX_SAFE_INTEGER))return createResponse(400,{success:false,message:'INVALID_DISCOUNT_TERMS'});
        const original=fence(old,'view');
        const params = {
            TableName: DISCOUNTS_TABLE,
            Key: {
                discountId: discountId
            },
            UpdateExpression: updateExpression,
            ConditionExpression: original.ConditionExpression,
            ExpressionAttributeNames: {...original.ExpressionAttributeNames,...expressionAttributeNames},
            ExpressionAttributeValues: {...original.ExpressionAttributeValues,...expressionAttributeValues},
            ReturnValues: 'ALL_NEW'
        };

        const result = await dynamodb.send(new UpdateCommand(params));

        return createResponse(200, {
            success: true,
            message: 'Discount updated successfully',
            discount: {...result.Attributes,revision:revision(result.Attributes)}
        });
    } catch (error) {
        console.error('Error updating discount:', error);
        return discountFailure(error, 'Failed to update discount');
    }
}

// DELETE /discounts/{discountId} - Delete a discount
async function handleDeleteDiscount(dynamodb, businessId, discountId) {
    try {
        // First get the discount to verify ownership
        const getParams = {
            TableName: DISCOUNTS_TABLE,
            ConsistentRead: true,
            Key: {
                discountId: discountId
            }
        };

        const getResult = await dynamodb.send(new GetCommand(getParams));

        if (!getResult.Item) {
            return createResponse(404, { success: false, message: 'Discount not found' });
        }

        // Check if the discount belongs to the business
        if (getResult.Item.businessId !== businessId) {
            return createResponse(403, { success: false, message: 'Access denied to this discount' });
        }

        // Now delete the discount
        const params = {
            TableName: DISCOUNTS_TABLE,
            Key: {
                discountId: discountId
            },
            ConditionExpression: 'businessId = :business',
            ExpressionAttributeValues: { ':business': businessId }
        };

        await dynamodb.send(new DeleteCommand(params));

        return createResponse(200, {
            success: true,
            message: 'Discount deleted successfully'
        });
    } catch (error) {
        console.error('Error deleting discount:', error);
        return discountFailure(error, 'Failed to delete discount');
    }
}

// PATCH /discounts/{discountId}/toggle-status - Toggle discount status
async function handleToggleDiscountStatus(dynamodb, businessId, discountId) {
    try {
        // Get current discount
        const getParams = {
            TableName: DISCOUNTS_TABLE,
            ConsistentRead: true,
            Key: {
                discountId: discountId
            }
        };

        const result = await dynamodb.send(new GetCommand(getParams));
        if (!result.Item) {
            return createResponse(404, { success: false, message: 'Discount not found' });
        }

        // Check if the discount belongs to the business
        if (result.Item.businessId !== businessId) {
            return createResponse(403, { success: false, message: 'Access denied to this discount' });
        }

        const currentStatus = result.Item.status;
        const newStatus = currentStatus === 'active' ? 'paused' : 'active';
        if (newStatus === 'active' && result.Item.requiresSharedFunding === true) {
            const {Item:binding} = await dynamodb.send(new GetCommand({
                TableName:sharingLock.TABLE, ConsistentRead:true,
                Key:{pk:'BRANCH#'+businessId, sk:'COMMERCIAL_SHARING#MERCHANT#'+discountId},
            }));
            if (!binding || binding.ownerId !== merchantRequestContext.getStore()?.sub || binding.businessId !== businessId)
                return createResponse(409, {success:false, message:'DISCOUNT_FUNDING_REQUIRED'});
        }
        if (process.env.ENVIRONMENT === 'production' && result.Item.type === 'freeDelivery' && newStatus === 'active') {
            return createResponse(409, {success:false, message:'OFFER_DELIVERY_POLICY_REQUIRED'});
        }

        const updateParams = {
            TableName: DISCOUNTS_TABLE,
            Key: {
                discountId: discountId
            },
            UpdateExpression: 'SET #status = :status, #updatedAt = :updatedAt',
            ExpressionAttributeNames: {
                '#status': 'status',
                '#updatedAt': 'updated_at'
            },
            ExpressionAttributeValues: {
                ':status': newStatus,
                ':updatedAt': new Date().toISOString()
            },
            ReturnValues: 'ALL_NEW'
        };

        let attributes;
        if (newStatus === 'active' && result.Item.templateRef && !result.Item.templatePublishedAt) {
            const { condition } = await verifyTemplateWrite(
                dynamodb, merchantRequestContext.getStore(), result.Item.templateRef, result.Item, process.env,
            );
            const { ReturnValues, ...update } = updateParams;
            const publishedAt = update.ExpressionAttributeValues[':updatedAt'];
            update.UpdateExpression += ', templatePublishedAt = :publishedAt';
            update.ConditionExpression = '#status = :previous AND businessId = :businessId AND templateRef = :ref AND attribute_not_exists(templatePublishedAt)';
            Object.assign(update.ExpressionAttributeValues, {
                ':previous': currentStatus,
                ':businessId': businessId,
                ':ref': result.Item.templateRef,
                ':publishedAt': publishedAt,
            });
            await dynamodb.send(new TransactWriteCommand({ TransactItems: [condition, { Update: update }] }));
            attributes = { ...result.Item, status: newStatus, updated_at: publishedAt, templatePublishedAt: publishedAt };
        } else {
            attributes = (await dynamodb.send(new UpdateCommand(updateParams))).Attributes;
        }

        return createResponse(200, {
            success: true,
            message: `Discount status changed to ${newStatus}`,
            discount: attributes
        });
    } catch (error) {
        console.error('Error toggling discount status:', error);
        return discountFailure(error, 'Failed to toggle discount status');
    }
}

// Normalize a raw DynamoDB discount item to the camelCase shape the
// validation/calculation logic expects. The table stores snake_case
// (valid_from, minimum_order_amount, usage_limit, ...), so reading the
// camelCase names directly would silently disable those checks.
function normalizeDiscount(d) { return discountEngine.normalizeDiscount(d); }

async function priceDiscountSelection(db, businessId, items) {
    const catalog = await require('../shared/branch-product-pricing')
        .createStagingOrderGoodsPricing({db})
        .price({branchId: businessId, items: items.map(item => discountGoodsSelection({
            ...item, id: item.id || item.itemId || item.dishId,
        }))});
    const selected = catalog.lines.map(line => ({
        itemId: line.productId,
        lineId: line.lineId ?? line.productId,
        hasPaidOptions: line.optionPrices?.some(option => option.unitChargeMinor > 0),
        quantity: line.quantity,
        price: line.unitPrice.minorAmount,
        categoryId: Object.hasOwn(catalog.categoryByProduct, line.productId)
            ? catalog.categoryByProduct[line.productId] : null,
    }));
    return { totalMinor: catalog.goodsGross.minorAmount, selected, catalog };
}

async function previewOwnerOffer(db, businessId, {items, previewTerms: terms}, funding) {
    if (!terms || typeof terms !== 'object' || Array.isArray(terms) ||
        !Array.isArray(items) || items.length < 1 || items.length > 40 ||
        !['percentage', 'fixedAmount'].includes(terms.type) ||
        items.some(item => !item || typeof item !== 'object' || Array.isArray(item))) {
        return createResponse(400, {success: false, message: 'INVALID_OFFER_PREVIEW'});
    }
    const mealBundle = terms.mealBundle;
    if (mealBundle !== undefined && (terms.gift !== undefined || terms.buyGet !== undefined ||
        terms.type !== 'fixedAmount' || terms.calculationMode !== 'order' || terms.applicability !== 'allItems' ||
        terms.maxDiscountAmount != null || terms.applicableItemIds?.length || terms.applicableCategoryIds?.length))
        return createResponse(400, {success: false, message: 'INVALID_MEAL_BUNDLE_TERMS'});
    const gift = terms.gift === undefined ? null : giftTerms(terms.gift);
    if (gift && (terms.buyGet !== undefined || terms.type !== 'fixedAmount' ||
        terms.calculationMode !== 'order' || terms.applicability !== 'allItems' ||
        terms.maxDiscountAmount != null || terms.minimumOrderAmount != null ||
        terms.applicableItemIds?.length || terms.applicableCategoryIds?.length))
        return createResponse(400, {success: false, message: 'INVALID_GIFT_TERMS'});
    const benefit = terms.buyGet;
    if (benefit !== undefined && (
        !benefit || benefit.version !== 1 || terms.type !== 'fixedAmount' ||
        terms.calculationMode === 'perItem' || terms.applicability !== 'specificItems' ||
        !Array.isArray(terms.applicableItemIds) || terms.applicableItemIds.length !== 1 ||
        terms.applicableItemIds[0] !== benefit.productId ||
        typeof benefit.lineId !== 'string' ||
        (benefit.lineId !== benefit.productId && !/^CONFIG#[a-f0-9]{64}$/.test(benefit.lineId)) ||
        terms.maxDiscountAmount != null
    )) {
        return createResponse(409, {success: false, message: 'OFFER_BUY_GET_UNAVAILABLE'});
    }
    validateUsageTerms(terms);
    const discount = normalizeDiscount({
        type: terms.type, value: benefit || gift || mealBundle !== undefined ? 1 : terms.value, calculationMode: terms.calculationMode,
        applicability: terms.applicability, minimumOrderAmount: terms.minimumOrderAmount,
        applicable_item_ids: terms.applicableItemIds || [],
        applicable_category_ids: terms.applicableCategoryIds || [],
        maxDiscountAmount: terms.maxDiscountAmount,
        ...(terms.unitDiscount != null ? {unitDiscount:terms.unitDiscount} : {}),
        perCustomerLimit: terms.perCustomerLimit,
        validFrom: terms.validFrom, validTo: terms.validTo,
        weeklySchedule: terms.weeklySchedule,
        status: 'active',
    });
    const paidCart = await priceDiscountSelection(db, businessId, items);
    const {totalMinor, selected} = paidCart;
    if (discount.applicability === 'specificCategories' && selected.some(item => item.categoryId == null)) {
        return createResponse(409, {success: false, message: 'GOODS_PRICING_UNSUPPORTED'});
    }
    const validation = discountEngine.validateDiscount(discount, totalMinor);
    if (!validation.valid) {
        const message = validation.code || 'OFFER_PREVIEW_TERMS_NOT_MET';
        return createResponse(400, {success: false, message});
    }
    if (gift) {
        const pricing = require('../shared/branch-product-pricing').createStagingOrderGoodsPricing({db});
        const {customerGoodsMinor, discountMinor, goodsGrossMinor, giftPreview} = await pricing.quoteGift(paidCart.catalog, gift);
        return createResponse(200, {success: true, previewOnly: true,
            customerGoodsMinor, discountMinor, goodsGrossMinor, giftPreview});
    }
    if (mealBundle !== undefined) {
        const catalog = require('../shared/branch-product-pricing');
        const normalized = catalog.mealBundleTerms(mealBundle);
        const plan = catalog.planMealBundle(paidCart.catalog, normalized);
        const {amount} = plan;
        const choices = amount > 0 && normalized.components.some(component => component.alternatives?.length)
            ? await priceBundleChoices(db, businessId, normalized) : null;
        return createResponse(200, {success: true, previewOnly: true, goodsGrossMinor: totalMinor,
            customerGoodsMinor: totalMinor - amount, discountMinor: amount, eligible: amount > 0,
            ...(plan.upgradeMinor ? {mealBundleUpgradeMinor:plan.upgradeMinor} : {}),
            ...(choices ? {mealBundleMaximumDiscountMinor:choices.amount} : {}),
            ...(amount > 0 ? {mealBundleReview:choices?.review ??
                mealBundleReview(businessId, normalized, paidCart.catalog, plan)} : {})});
    }
    const plan = benefit && require('../shared/buy-get-benefit').planBuyGet(
        selected.filter(item => item.itemId === benefit.productId &&
            item.lineId === benefit.lineId && !item.hasPaidOptions),
        benefit,
    );
    if (plan && plan.amount === 0) {
        return createResponse(409, {success: false, message: 'OFFER_NO_SAVINGS'});
    }
    const capped = terms.unitDiscount != null
        ? require('../shared/branch-product-pricing').planCappedUnitDiscount(paidCart.catalog, discount)
        : null;
    const discountMinor = plan?.amount ?? capped?.amount ??
        discountEngine.calculateCheckoutDiscountAmount(discount, totalMinor, selected, 0);
    let fundingPreview;
    if (funding) {
        // The agreement rounds the merchant share down to whole IQD and assigns the remainder to Wizz.
        const merchantIqd=Number(BigInt(discountMinor)*BigInt(funding.merchantNumerator)/(1000n*BigInt(funding.denominator)));
        const platformMinor=discountMinor-merchantIqd*1000;
        fundingPreview={
            version:funding.version,merchantMinor:merchantIqd*1000,platformMinor,
            budgetAvailable:merchantIqd<=funding.balance.merchant.availableIqd&&
                platformMinor<=funding.balance.platform.availableIqd*1000,
        };
    }
    return createResponse(200, {
        success: true, previewOnly: true, goodsGrossMinor: totalMinor,
        ...(fundingPreview ? {fundingPreview} : {}),
        discountMinor, customerGoodsMinor: totalMinor - discountMinor,
        ...((terms.targetRegionIds?.length || terms.excludedRegionIds?.length) ? {addressEligibilityChecked:false} : {}),
        ...((terms.firstOrderAtOrganization === true || (terms.merchantAudience !== undefined && terms.merchantAudience !== 'all')) ? {customerEligibilityChecked:false} : {}),
    });
}

// POST /discounts/validate-discount - Validate if discount can be applied to an order
async function handleValidateDiscount(dynamodb, businessId, orderData) {
    try {
        if (Object.hasOwn(orderData, 'previewTerms')) {
            return await previewOwnerOffer(dynamodb, businessId, orderData);
        }
        const { discountId, orderTotal, items, deliveryFee } = orderData;
        if(hasDiscountCustomizations(items))return createResponse(409,{success:false,valid:false,message:'UNSUPPORTED_DISCOUNT_ITEMS'});

        if (!discountId || orderTotal === undefined || !Array.isArray(items)) {
            return createResponse(400, {
                success: false,
                message: 'Missing required fields: discountId, orderTotal, items'
            });
        }

        // Get discount
        const getParams = {
            TableName: DISCOUNTS_TABLE,
            Key: {
                discountId: discountId
            }
        };

        const result = await dynamodb.send(new GetCommand(getParams));
        if (!result.Item) {
            return createResponse(404, { success: false, message: 'Discount not found' });
        }

        const discount = normalizeDiscount(result.Item);

        // Check if the discount belongs to the business
        if (discount.businessId !== businessId) {
            return createResponse(403, { success: false, message: 'Access denied to this discount' });
        }
        if (result.Item.mealBundle !== undefined)
            return createResponse(409, {success: false, message: 'OFFER_MEAL_BUNDLE_UNAVAILABLE'});
        if (result.Item.gift !== undefined)
            return createResponse(409, {success: false, message: 'OFFER_GIFT_PREVIEW_ONLY'});
        if (result.Item.buyGet !== undefined) {
            return createResponse(409, {success: false, valid: false, message: 'OFFER_BUY_GET_UNAVAILABLE'});
        }


        const {totalMinor, selected} = await priceDiscountSelection(dynamodb, businessId, items);
        const validation=discountEngine.validateDiscount(discount,totalMinor);
        if(!validation.valid)return createResponse(400,{success:false,valid:false,message:validation.message});
        const scoped=selected.filter(i=>discount.applicability==='specificItems'?(discount.applicable_item_ids||[]).includes(i.itemId):discount.applicability==='specificCategories'?(discount.applicable_category_ids||[]).includes(i.categoryId):true);
        if(['specificItems','specificCategories'].includes(discount.applicability)&&!scoped.length)return createResponse(400,{success:false,valid:false,message:'NO_ELIGIBLE_ITEMS'});
        const discountAmount=discountEngine.calculateCheckoutDiscountAmount(discount,totalMinor,selected,discountEngine.decimalThousand(deliveryFee||0))/1000;
        if(discountAmount===0)return createResponse(409,{success:false,valid:false,message:'OFFER_NO_SAVINGS'});
        return createResponse(200, {
            success: true,
            valid: true,
            discountAmount,
            previewOnly:true,
            eligibilityRequiresCustomer:true,
            discount
        });
    } catch (error) {
        console.error('Error validating discount:', error.name, error.code);
        if (error.message === 'INVALID_GIFT_TERMS') return createResponse(400, {success: false, message: error.message});
        if (['GIFT_PUBLISHED_MENU_REQUIRED', 'GIFT_PRODUCT_UNAVAILABLE', 'GIFT_STOCK_UNAVAILABLE'].includes(error.message))
            return createResponse(409, {success: false, message: error.message});
        if (error.status === 400) return createResponse(400, {success: false, message: 'INVALID_OFFER_PREVIEW'});
        if (['UNSUPPORTED_DISCOUNT_ITEMS', 'OFFER_BUY_GET_UNAVAILABLE', 'OFFER_MEAL_BUNDLE_UNAVAILABLE'].includes(error.message)) return createResponse(409, {success: false, message: error.message});
        if(['INVALID_GOODS_SELECTION','GOODS_UNAVAILABLE','GOODS_PRICING_UNSUPPORTED','GOODS_PRICING_UNAVAILABLE'].includes(error.code))return createResponse(error.code==='GOODS_PRICING_UNAVAILABLE'?503:409,{success:false,valid:false,message:error.code});
        return createResponse(500, { success: false, message: 'Failed to validate discount' });
    }
}

// POST /discounts/apply-discount - Apply discount to an order
async function handleApplyDiscount() {
    // Usage belongs to the atomic customer order transaction. Preview never consumes another use.
    return createResponse(409, {success:false, code:'DISCOUNT_REDEMPTION_REQUIRES_ORDER', message:'يُسجل استخدام الخصم عند تأكيد الطلب.'});
}

// GET /discounts/stats - Get discount statistics
async function handleGetDiscountStats(dynamodb, businessId) {
    try {
        const discounts = await readBusinessDiscounts(dynamodb, businessId);

        const stats = {
            totalDiscounts: discounts.length,
            activeDiscounts: discounts.filter(d => d.status === 'active').length,
            expiredDiscounts: discounts.filter(d => new Date(d.validTo || d.valid_to) <= new Date()).length,
            totalUsage: discounts.reduce((sum, d) => sum + (d.usageCount ?? d.usage_count ?? 0), 0),
            discountsByType: {}
        };

        // Group by type
        const types = ['percentage', 'fixedAmount', 'freeDelivery'];
        types.forEach(type => {
            stats.discountsByType[type] = discounts.filter(d => d.type === type).length;
        });

        return createResponse(200, {
            success: true,
            stats
        });
    } catch (error) {
        console.error('Error getting discount stats:', error);
        return createResponse(error.statusCode || 500, { success: false, message: 'Failed to retrieve discount statistics' });
    }
}

module.exports.handler=merchantHandler(module.exports.handler,{db:DynamoDBDocumentClient.from(new DynamoDBClient({region:"us-east-1"}))});
