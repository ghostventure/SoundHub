'use strict';

var crypto = require('crypto');
var express = require('express');
var S3Client = require('@aws-sdk/client-s3').S3Client;
var createPresignedPost = require('@aws-sdk/s3-presigned-post').createPresignedPost;
var sharedRateLimit = require('./nativeRateLimit');
var router = express.Router();
var signer;
var RATE_WINDOW_MS = 15 * 60 * 1000;

var MEDIA_TYPES = {
  audio: {
    'audio/mpeg': {extension: 'mp3', maxBytes: 50 * 1024 * 1024},
    'audio/mp4': {extension: 'm4a', maxBytes: 50 * 1024 * 1024},
    'audio/aac': {extension: 'aac', maxBytes: 50 * 1024 * 1024},
    'audio/wav': {extension: 'wav', maxBytes: 50 * 1024 * 1024},
    'audio/x-wav': {extension: 'wav', maxBytes: 50 * 1024 * 1024},
    'audio/ogg': {extension: 'ogg', maxBytes: 50 * 1024 * 1024},
    'audio/flac': {extension: 'flac', maxBytes: 50 * 1024 * 1024}
  },
  profileImage: {
    'image/jpeg': {extension: 'jpg', maxBytes: 5 * 1024 * 1024},
    'image/png': {extension: 'png', maxBytes: 5 * 1024 * 1024},
    'image/webp': {extension: 'webp', maxBytes: 5 * 1024 * 1024}
  }
};

function requireAuth(req, res, next) {
  var userId = req.session && Number(req.session.userId);
  if (!isFinite(userId) || Math.floor(userId) !== userId || userId < 1) {
    return res.status(401).json({error: 'authentication_required'});
  }
  req.nativeUserId = userId;
  next();
}

function sameOrigin(req, res, next) {
  var origin = req.get('origin');
  if (!origin) return next();
  if (origin !== req.protocol + '://' + req.get('host')) {
    return res.status(403).json({error: 'origin_not_allowed'});
  }
  next();
}

function limitUploadSignatures(req, res, next) {
  var now = Date.now();
  var address = req.ip || (req.connection && req.connection.remoteAddress) || 'unknown';
  sharedRateLimit.consume('upload:' + address, now, RATE_WINDOW_MS, function(error, count) {
    if (error) return res.status(503).json({error: 'media_storage_unavailable'});
    if (count > 12) return res.status(429).json({error: 'too_many_upload_requests'});
    next();
  });
}

function getSigner() {
  var bucket = process.env.SOUNDHUB_S3_BUCKET;
  var region = process.env.AWS_REGION || process.env.AWS_DEFAULT_REGION;
  var publicBase = process.env.SOUNDHUB_PUBLIC_MEDIA_BASE_URL;
  var endpointValue = process.env.SOUNDHUB_S3_ENDPOINT;
  var publicURL;
  try { publicURL = new URL(publicBase); } catch (error) { return null; }
  if (!bucket || !region || publicURL.protocol !== 'https:' || !publicURL.host ||
      publicURL.search || publicURL.hash) return null;
  var endpoint;
  if (endpointValue) {
    try { endpoint = new URL(endpointValue); } catch (endpointError) { return null; }
    if (endpoint.protocol !== 'https:' || !endpoint.host || endpoint.username || endpoint.password) return null;
  }
  if (!signer) {
    // The SDK reads AWS_ACCESS_KEY_ID/AWS_SECRET_ACCESS_KEY or an attached
    // instance/task role. Credentials are never sent to the native client.
    signer = {bucket: bucket, client: new S3Client({
      region: region,
      endpoint: endpoint && endpoint.toString(),
      forcePathStyle: process.env.SOUNDHUB_S3_FORCE_PATH_STYLE === '1'
    })};
  }
  return signer;
}

router.post('/sign', sameOrigin, requireAuth, limitUploadSignatures, function(req, res) {
  var config = getSigner();
  if (!config) return res.status(503).json({error: 'media_storage_not_configured'});
  var body = req.body || {};
  var kind = body.kind;
  var contentType = typeof body.contentType === 'string' ? body.contentType.toLowerCase() : '';
  var contentLength = Number(body.contentLength);
  var kindAllowed = Object.prototype.hasOwnProperty.call(MEDIA_TYPES, kind);
  var kindTypes = kindAllowed ? MEDIA_TYPES[kind] : null;
  var typeInfo = kindTypes && Object.prototype.hasOwnProperty.call(kindTypes, contentType)
    ? kindTypes[contentType]
    : null;
  if (!typeInfo || !isFinite(contentLength) || Math.floor(contentLength) !== contentLength ||
      contentLength < 1 || contentLength > typeInfo.maxBytes) {
    return res.status(400).json({error: 'invalid_upload'});
  }

  var group = kind === 'audio' ? 'audio' : 'profile-images';
  var objectKey = 'native/' + req.nativeUserId + '/' + group + '/' + crypto.randomBytes(18).toString('hex') + '.' + typeInfo.extension;
  var fields = {key: objectKey, 'Content-Type': contentType};
  var conditions = [
    {key: objectKey},
    {'Content-Type': contentType},
    ['content-length-range', contentLength, contentLength]
  ];
  createPresignedPost(config.client, {
    Bucket: config.bucket,
    Key: objectKey,
    Fields: fields,
    Conditions: conditions,
    Expires: 5 * 60
  }).then(function(post) {
    var base = process.env.SOUNDHUB_PUBLIC_MEDIA_BASE_URL.replace(/\/+$/, '');
    return res.json({
      uploadUrl: post.url,
      fields: post.fields,
      publicURL: base + '/' + objectKey.split('/').map(encodeURIComponent).join('/'),
      objectKey: objectKey,
      expiresIn: 300
    });
  }).catch(function(error) {
    if (error) {
      console.error('native media URL signing failed:', error.message);
      return res.status(503).json({error: 'media_storage_unavailable'});
    }
  });
});

module.exports = router;
