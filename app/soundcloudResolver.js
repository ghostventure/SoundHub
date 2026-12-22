'use strict';

var express = require('express');
var https = require('https');
var url = require('url');
var nativeRateLimit = require('./nativeRateLimit');

var router = express.Router();
var API_HOST = 'api.soundcloud.com';
var AUTH_HOST = 'secure.soundcloud.com';
var REQUEST_TIMEOUT_MS = 8000;
var MAX_RESPONSE_BYTES = 1024 * 1024;
var MAX_TOKEN_RESPONSE_BYTES = 64 * 1024;
var MAX_REDIRECTS = 2;
var RATE_WINDOW_MS = 15 * 60 * 1000;
var MAX_RESOLVES_PER_WINDOW = 60;
var cachedAccessToken = null;
var cachedRefreshToken = null;
var accessTokenExpiresAt = 0;
var tokenRequestInFlight = false;
var tokenRequestCallbacks = [];
var ALLOWED_TRACK_HOSTS = {
  'soundcloud.com': true,
  'www.soundcloud.com': true,
  'm.soundcloud.com': true,
  'on.soundcloud.com': true
};

function validTrackURL(value) {
  if (typeof value !== 'string' || value.length < 12 || value.length > 2048) {
    return false;
  }

  var parsed = url.parse(value);
  var hostname = (parsed.hostname || '').toLowerCase();
  return parsed.protocol === 'https:' &&
    ALLOWED_TRACK_HOSTS[hostname] === true &&
    !parsed.auth &&
    (!parsed.port || parsed.port === '443') &&
    !!parsed.pathname &&
    parsed.pathname !== '/';
}

function apiRequest(pathname, token, redirects, callback) {
  if (redirects > MAX_REDIRECTS || typeof pathname !== 'string' || pathname.charAt(0) !== '/' ||
      pathname.indexOf('\r') !== -1 || pathname.indexOf('\n') !== -1) {
    return callback(new Error('Invalid SoundCloud API redirect.'));
  }

  var completed = false;
  function finish(error, payload) {
    if (completed) { return; }
    completed = true;
    callback(error, payload);
  }

  var request = https.get({
    hostname: API_HOST,
    port: 443,
    path: pathname,
    method: 'GET',
    headers: {
      Accept: 'application/json',
      Authorization: 'OAuth ' + token
    }
  }, function(response) {
    var status = response.statusCode || 0;
    var location = response.headers.location;

    if (status >= 300 && status < 400 && location) {
      response.resume();
      var redirected = url.parse(url.resolve('https://' + API_HOST, location));
      if (redirected.protocol !== 'https:' || redirected.hostname !== API_HOST ||
          redirected.auth || redirected.port && redirected.port !== '443') {
        return finish(new Error('SoundCloud returned an unsafe API redirect.'));
      }
      return apiRequest(redirected.path || '/', token, redirects + 1, finish);
    }

    if (status < 200 || status >= 300) {
      response.resume();
      return finish(new Error('SoundCloud API returned HTTP ' + status + '.'));
    }

    var chunks = [];
    var size = 0;
    response.on('data', function(chunk) {
      size += chunk.length;
      if (size > MAX_RESPONSE_BYTES) {
        request.abort();
        return finish(new Error('SoundCloud response exceeded the size limit.'));
      }
      chunks.push(chunk);
    });
    response.on('end', function() {
      var payload;
      try {
        payload = JSON.parse(Buffer.concat(chunks).toString('utf8'));
      } catch (error) {
        return finish(new Error('SoundCloud returned invalid JSON.'));
      }
      finish(null, payload);
    });
  });

  request.setTimeout(REQUEST_TIMEOUT_MS, function() {
    request.abort();
    finish(new Error('SoundCloud request timed out.'));
  });
  request.on('error', function(error) {
    finish(error);
  });
}

function safeArtworkURL(value) {
  if (typeof value !== 'string') { return null; }
  var parsed = url.parse(value);
  var hostname = (parsed.hostname || '').toLowerCase();
  if (parsed.protocol !== 'https:' || parsed.auth || parsed.port && parsed.port !== '443') {
    return null;
  }
  if (hostname !== 'soundcloud.com' && hostname.slice(-11) !== '.sndcdn.com') {
    return null;
  }
  return value;
}

function safePlaybackURL(value) {
  if (typeof value !== 'string' || value.length > 4096) { return null; }
  var parsed = url.parse(value);
  var hostname = (parsed.hostname || '').toLowerCase();
  if (parsed.protocol !== 'https:' || parsed.auth || parsed.port && parsed.port !== '443') {
    return null;
  }
  if (hostname !== 'playback.media-streaming.soundcloud.cloud' &&
      hostname.slice(-11) !== '.sndcdn.com' &&
      hostname.slice(-17) !== '.soundcloud.cloud') {
    return null;
  }
  var query = parsed.query || '';
  if (/(^|&)(oauth_token|access_token)=/i.test(query)) { return null; }
  return value;
}

function trackResourceID(track) {
  var value = track && (track.urn || track.id);
  if (typeof value !== 'string' && typeof value !== 'number') { return null; }
  value = String(value);
  if (!value || value.length > 160 || !/^[A-Za-z0-9:_-]+$/.test(value)) { return null; }
  return value;
}

function streamURL(streams) {
  if (!streams || typeof streams !== 'object') { return null; }
  // AAC HLS is the current full-track format. Preview is a fallback for tracks
  // whose API response exposes a preview but no full stream.
  var candidates = [
    streams.hls_aac_160_url,
    streams.hls_aac_128_url,
    streams.hls_aac_96_url,
    streams.preview_mp3_128_url
  ];
  for (var i = 0; i < candidates.length; i += 1) {
    var safe = safePlaybackURL(candidates[i]);
    if (safe) { return safe; }
  }
  return null;
}

function requireSignedIn(req, res) {
  if (!req.session || !req.session.userId) {
    res.status(401).json({ error: 'Sign in to SoundHub before importing a track.' });
    return false;
  }
  return true;
}

function limitSoundCloudRequests(req, res, next) {
  var userID = String(req.session.userId);
  var address = req.ip || (req.connection && req.connection.remoteAddress) || 'unknown';
  nativeRateLimit.consume('soundcloud:' + userID + ':' + address, Date.now(), RATE_WINDOW_MS, function(error, count) {
    if (error) {
      console.error('SoundCloud resolver rate limit unavailable:', error.message);
      return res.status(503).json({error: 'soundcloud_temporarily_unavailable'});
    }
    if (count > MAX_RESOLVES_PER_WINDOW) return res.status(429).json({error: 'too_many_soundcloud_requests'});
    next();
  });
}

function postOAuthToken(parameters, authorization, callback) {
  var body = new URLSearchParams(parameters).toString();
  var headers = {
    Accept: 'application/json',
    'Content-Type': 'application/x-www-form-urlencoded',
    'Content-Length': Buffer.byteLength(body)
  };
  if (authorization) { headers.Authorization = authorization; }

  var completed = false;
  function finish(error, payload) {
    if (completed) { return; }
    completed = true;
    callback(error, payload);
  }

  var request = https.request({
    hostname: AUTH_HOST,
    port: 443,
    path: '/oauth/token',
    method: 'POST',
    headers: headers
  }, function(response) {
    if ((response.statusCode || 0) < 200 || (response.statusCode || 0) >= 300) {
      response.resume();
      return finish(new Error('SoundCloud token exchange failed.'));
    }

    var chunks = [];
    var size = 0;
    response.on('data', function(chunk) {
      size += chunk.length;
      if (size > MAX_TOKEN_RESPONSE_BYTES) {
        request.destroy();
        return finish(new Error('SoundCloud token response exceeded the size limit.'));
      }
      chunks.push(chunk);
    });
    response.on('end', function() {
      var payload;
      try {
        payload = JSON.parse(Buffer.concat(chunks).toString('utf8'));
      } catch (error) {
        return finish(new Error('SoundCloud returned an invalid token response.'));
      }
      if (!payload || typeof payload.access_token !== 'string' ||
          !payload.access_token || /[\r\n]/.test(payload.access_token)) {
        return finish(new Error('SoundCloud token response was incomplete.'));
      }
      finish(null, payload);
    });
    response.on('error', finish);
  });

  request.setTimeout(REQUEST_TIMEOUT_MS, function() {
    request.destroy(new Error('SoundCloud token request timed out.'));
  });
  request.on('error', finish);
  request.end(body);
}

function getAccessToken(callback) {
  var staticToken = String(process.env.SOUNDCLOUD_ACCESS_TOKEN || '').trim();
  if (staticToken) {
    if (/[\r\n]/.test(staticToken)) { return callback(new Error('Invalid SoundCloud access token.')); }
    return callback(null, staticToken);
  }

  var clientID = String(process.env.SOUNDCLOUD_CLIENT_ID || '').trim();
  var clientSecret = String(process.env.SOUNDCLOUD_CLIENT_SECRET || '').trim();
  if (!clientID || !clientSecret || /[\r\n]/.test(clientID) || /[\r\n]/.test(clientSecret)) {
    return callback(new Error('SoundCloud app credentials are not configured.'));
  }

  if (cachedAccessToken && Date.now() < accessTokenExpiresAt - 60000) {
    return callback(null, cachedAccessToken);
  }

  tokenRequestCallbacks.push(callback);
  if (tokenRequestInFlight) { return; }
  tokenRequestInFlight = true;

  var useRefreshToken = !!cachedRefreshToken;
  var parameters = useRefreshToken
    ? {grant_type: 'refresh_token', client_id: clientID, client_secret: clientSecret,
       refresh_token: cachedRefreshToken}
    : {grant_type: 'client_credentials'};
  var authorization = useRefreshToken
    ? null
    : 'Basic ' + Buffer.from(clientID + ':' + clientSecret).toString('base64');

  postOAuthToken(parameters, authorization, function(error, payload) {
    if (!error) {
      cachedAccessToken = payload.access_token;
      if (typeof payload.refresh_token === 'string' && payload.refresh_token) {
        cachedRefreshToken = payload.refresh_token;
      }
      var expiresIn = Number(payload.expires_in);
      accessTokenExpiresAt = Date.now() + (Number.isFinite(expiresIn) && expiresIn > 0
        ? expiresIn * 1000
        : 3600 * 1000);
    }

    var callbacks = tokenRequestCallbacks;
    tokenRequestCallbacks = [];
    tokenRequestInFlight = false;
    callbacks.forEach(function(done) { done(error, error ? null : cachedAccessToken); });
  });
}

function resolveTrack(req, res, callback) {
  var trackURL = req.body && req.body.url;
  if (!validTrackURL(trackURL)) {
    res.status(400).json({ error: 'Enter a valid HTTPS SoundCloud track URL.' });
    return;
  }
  getAccessToken(function(tokenError, token) {
    if (tokenError) {
      return res.status(503).json({ error: 'SoundCloud is not configured or could not authenticate on this server.' });
    }
    apiRequest('/resolve?url=' + encodeURIComponent(trackURL), token, 0, function(error, track) {
      if (error) {
        return res.status(502).json({ error: 'SoundCloud could not resolve this track.' });
      }
      if (!track || track.kind !== 'track' || typeof track.title !== 'string') {
        return res.status(422).json({ error: 'The SoundCloud URL did not resolve to a track.' });
      }
      callback(track, token, trackURL);
    });
  });
}

router.post('/resolve', function(req, res, next) {
  if (!requireSignedIn(req, res)) { return; }
  limitSoundCloudRequests(req, res, function() { resolveTrack(req, res, function(track, token, trackURL) {
    res.json({
      track: {
        title: track.title.slice(0, 300),
        artist: String(track.metadata_artist || track.user && track.user.username || '').slice(0, 200),
        genre: String(track.genre || '').slice(0, 120),
        description: String(track.description || '').slice(0, 5000),
        permalink: validTrackURL(track.permalink_url) ? track.permalink_url : trackURL,
        artworkURL: safeArtworkURL(track.artwork_url || track.user && track.user.avatar_url),
        playableURL: null
      }
    });
  }); });
});

router.post('/playback', function(req, res) {
  if (!requireSignedIn(req, res)) { return; }
  limitSoundCloudRequests(req, res, function() { resolveTrack(req, res, function(track, token) {
    var resourceID = trackResourceID(track);
    if (!resourceID) {
      return res.status(422).json({ error: 'SoundCloud track has no supported playback identifier.' });
    }
    var streamPath = '/tracks/' + encodeURIComponent(resourceID) + '/streams';
    apiRequest(streamPath, token, 0, function(error, streams) {
      if (error) {
        return res.status(502).json({ error: 'SoundCloud could not provide a playable stream.' });
      }
      var playableURL = streamURL(streams);
      if (!playableURL) {
        return res.status(422).json({ error: 'This SoundCloud track has no supported playable stream.' });
      }
      res.set('Cache-Control', 'no-store');
      res.json({ playableURL: playableURL });
    });
  }); });
});

module.exports = router;
