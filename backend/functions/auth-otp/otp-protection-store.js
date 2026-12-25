'use strict';

const {DynamoDBClient} = require('@aws-sdk/client-dynamodb');
const {DynamoDBDocumentClient, GetCommand, PutCommand} = require('@aws-sdk/lib-dynamodb');
const {SSMClient, GetParameterCommand} = require('@aws-sdk/client-ssm');
const {createProtection} = require('./otp-protection');

const db = DynamoDBDocumentClient.from(new DynamoDBClient({}));
const ssm = new SSMClient({});
const TableName = process.env.OTP_PROTECTION_TABLE;
let protection;

function rowKey(pk) {
  return {pk, sk: 'LIMITS#v1'};
}

const store = {
  async get(pk) {
    return (await db.send(new GetCommand({TableName, Key: rowKey(pk), ConsistentRead: true}))).Item;
  },
  async put(pk, previous, state) {
    try {
      await db.send(new PutCommand({
        TableName, Item: {...rowKey(pk), ...state},
        ConditionExpression: previous === undefined ? 'attribute_not_exists(pk)' : '#version = :previous',
        ...(previous === undefined ? {} : {
          ExpressionAttributeNames: {'#version': 'version'},
          ExpressionAttributeValues: {':previous': previous},
        }),
      }));
      return true;
    } catch (error) {
      if (error.name === 'ConditionalCheckFailedException') return false;
      throw error;
    }
  },
};

async function getProtection() {
  if (!TableName || !process.env.OTP_PROTECTION_KEY_PARAM) throw new Error('OTP_PROTECTION_UNAVAILABLE');
  if (!protection) {
    protection = ssm.send(new GetParameterCommand({
      Name: process.env.OTP_PROTECTION_KEY_PARAM, WithDecryption: true,
    })).then((result) => createProtection({store, secret: result.Parameter?.Value}))
      .catch(() => {
        protection = undefined;
        throw new Error('OTP_PROTECTION_UNAVAILABLE');
      });
  }
  return protection;
}

module.exports = {getProtection};
