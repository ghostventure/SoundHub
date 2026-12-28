'use strict';
var express = require('express');
var server = express();
var path = require('path');
var session = require('express-session');
var crypto = require('crypto');
var fs = require('fs');
var favicon = require('serve-favicon');
var bodyParser = require('body-parser');
var db = require('./db.js');
var SessionStore = require('./nativeSessionStore');
var sessionStore = new SessionStore();
var nativeRateLimit = require('./nativeRateLimit');

server.use(favicon(path.join(__dirname, '/assets', 'favicon.ico')));

server.use(function(req, res, next) {
  console.log(req.path);
  next();
});

server.use(function(req, res, next) {
  res.set('X-Content-Type-Options', 'nosniff');
  res.set('X-Frame-Options', 'DENY');
  res.set('Referrer-Policy', 'strict-origin-when-cross-origin');
  res.set('Permissions-Policy', 'camera=(), microphone=(), geolocation=()');
  if (process.env.NODE_ENV === 'production' && req.secure) {
    res.set('Strict-Transport-Security', 'max-age=31536000; includeSubDomains');
  }
  next();
});

// Native and legacy JSON requests are metadata-only. Keep a firm upper bound
// so malformed or oversized payloads cannot consume unbounded memory.
server.use(bodyParser.json({limit: '256kb'}));

server.use(function jsonBodyErrors(error, req, res, next) {
  if (error && error.type === 'entity.too.large') {
    return res.status(413).json({error: 'request_body_too_large'});
  }
  if (error && error.type === 'entity.parse.failed') {
    return res.status(400).json({error: 'invalid_json'});
  }
  next(error);
});

if (process.env.TRUST_PROXY === '1') server.set('trust proxy', 1);

var sessionSecret = process.env.SESSION_SECRET;
if (!sessionSecret) {
  if (process.env.NODE_ENV === 'production') {
    throw new Error('SESSION_SECRET must be configured in production.');
  }
  sessionSecret = crypto.randomBytes(32).toString('hex');
}
server.use(session({
  store: sessionStore,
  secret: sessionSecret,
  resave: false,
  saveUninitialized: false,
  cookie: {
    httpOnly: true,
    secure: process.env.NODE_ENV === 'production',
    sameSite: 'lax',
    maxAge: 7 * 24 * 60 * 60 * 1000
  }
}));

function sameOrigin(req, res, next) {
  var origin = req.get('origin');
  if (!origin) return next();
  if (origin !== req.protocol + '://' + req.get('host')) return res.status(403).json({error: 'origin_not_allowed'});
  next();
}

function requireLegacyAuth(req, res, next) {
  var userId = req.session && Number(req.session.userId);
  if (!isFinite(userId) || Math.floor(userId) !== userId || userId < 1) return res.status(401).json({error: 'authentication_required'});
  req.authUserId = userId;
  next();
}

function withExistingSong(songId, res, callback) {
  db.getSongById(songId, function(song, error) {
    if (error) return res.status(500).json({error: 'internal_error'});
    if (!song) return res.status(404).json({error: 'song_not_found'});
    callback(song);
  });
}

function establishLegacySession(req, res, userId, response) {
  req.session.regenerate(function(error) {
    if (error) return res.status(500).json({error: 'internal_error'});
    req.session.userId = Number(userId);
    req.session.save(function(saveError) {
      if (saveError) return res.status(500).json({error: 'internal_error'});
      res.json(response);
    });
  });
}

function safeLegacyUser(value) {
  var user = value && (value.dataValues || value);
  if (!user) return null;
  return {id: user.id, username: user.username, email: user.email || null, profilePic: user.profilePic || null};
}

function limitLegacyAuthentication(req, res, next) {
  var address = req.ip || (req.connection && req.connection.remoteAddress) || 'unknown';
  nativeRateLimit.consume('legacy-auth:' + address, Date.now(), 15 * 60 * 1000, function(error, count) {
    if (error) return res.status(503).json({error: 'authentication_temporarily_unavailable'});
    if (count > 12) return res.status(429).json({error: 'too_many_attempts'});
    next();
  });
}

server.use('/s3', sameOrigin, requireLegacyAuth, require('react-s3-uploader/s3router')({
    bucket: "soundhub",
    ACL: "public-read"
}));


/** DB ROUTES **/

server.get('/healthz', function(req, res) {
  res.set('Cache-Control', 'no-store');
  res.status(200).json({status: 'ok'});
});

server.get('/readyz', function(req, res) {
  res.set('Cache-Control', 'no-store');
  db.orm.authenticate().then(function() {
    res.status(200).json({status: 'ready'});
  }).catch(function() {
    res.status(503).json({status: 'unavailable'});
  });
});

server.use('/api/v2', require('./nativeApiV2'));
server.use('/api/v2/soundcloud', require('./soundcloudResolver'));
server.use('/api/v2/uploads', require('./nativeUploads'));

server.post('/login', sameOrigin, limitLegacyAuthentication, function(req, res) {
  var body = req.body || {};
  if (typeof body.username !== 'string' || body.username.length < 1 || body.username.length > 20 ||
      typeof body.password !== 'string' || body.password.length < 1 || body.password.length > 64) return res.status(400).json({error: 'invalid_credentials'});
  db.login(body.username, body.password, function(response, error) {
    if (error) return res.status(500).json({error: 'internal_error'});
    if (!response || !response.success || !response.user || !response.user[0]) return res.json(response || {success: false});
    response.user = [safeLegacyUser(response.user[0])];
    establishLegacySession(req, res, response.user[0].id, response);
  })
})

server.post('/signup', sameOrigin, limitLegacyAuthentication, function(req, res) {
  var body = req.body || {};
  var username = body.username;
  var password = body.password;
  var email = body.email;
  if (typeof username !== 'string' || !/^[A-Za-z0-9_]{1,20}$/.test(username) ||
      typeof password !== 'string' || password.length < 8 || password.length > 64 ||
      (email != null && (typeof email !== 'string' || email.length > 254))) return res.status(400).json({error: 'invalid_signup'});
  db.signup(username, password, email, function(response, error) {
    if (error) return res.status(500).json({error: 'internal_error'});
    if (!response || !response.success || !response.userData) return res.json(response || {success: false});
    response.userData = safeLegacyUser(response.userData);
    establishLegacySession(req, res, response.userData.id, response);
  });
})

server.post('/logout', sameOrigin, function(req, res) {
  if (!req.session) return res.status(204).end();
  req.session.destroy(function(error) {
    if (error) return res.status(500).json({error: 'internal_error'});
    res.clearCookie('connect.sid', {httpOnly: true, secure: process.env.NODE_ENV === 'production', sameSite: 'lax'});
    res.status(204).end();
  });
});

server.post('/getuser', requireLegacyAuth, function(req, res) {
  db.getuser(req.authUserId, function(response, error) {
    if (error) return res.status(500).json({error: 'internal_error'});
    res.send(safeLegacyUser(response));
  })
})

server.post('/updateUsername', sameOrigin, requireLegacyAuth, function(req, res) {
  var newname = req.body && req.body.newname;
  if (typeof newname !== 'string' || !/^[A-Za-z0-9_]{1,20}$/.test(newname)) return res.status(400).json({error: 'invalid_username'});
  db.updateUsername(req.authUserId, newname, function(data, error) {
    if (error) {
      if (error.name === 'SequelizeUniqueConstraintError') return res.status(409).json({error: 'username_unavailable'});
      return res.status(500).json({error: 'internal_error'});
    }
    res.send(data);
  })
})

server.post('/updateImg', sameOrigin, requireLegacyAuth, function(req, res) {
  var imgUrl = req.body && req.body.imgUrl;
  if (typeof imgUrl !== 'string' || imgUrl.length > 2048 || !/^https:\/\//i.test(imgUrl)) return res.status(400).json({error: 'invalid_profile_image'});
  db.updateImg(req.authUserId, imgUrl, function(data, error) {
    if (error) return res.status(500).json({error: 'internal_error'});
    res.send(data);
  })
})

server.post('/updatePassword', sameOrigin, requireLegacyAuth, function(req, res) {
  var newPass = req.body && req.body.newPass;
  if (typeof newPass !== 'string' || newPass.length < 8 || newPass.length > 64) return res.status(400).json({error: 'invalid_password'});
  db.updatePassword(req.authUserId, newPass, function(data, error) {
    if (error) return res.status(500).json({error: 'internal_error'});
    res.send(data);
  })
})

server.post('/addSong', sameOrigin, requireLegacyAuth, function(req, res) {  //** MVP **//
  var songData = req.body;
  if (!songData || typeof songData.title !== 'string' || !/^[A-Za-z0-9 ]{3,15}$/.test(songData.title) ||
      (songData.url != null && (typeof songData.url !== 'string' || songData.url.length > 2048 || !/^https:\/\//i.test(songData.url)))) return res.status(400).json({error: 'invalid_song'});
  if ((songData.parentId != null && (typeof songData.parentId !== 'string' || !/^[A-Za-z0-9_-]{1,128}$/.test(songData.parentId))) ||
      (songData.rootId != null && (typeof songData.rootId !== 'string' || !/^[A-Za-z0-9_-]{1,128}$/.test(songData.rootId)))) return res.status(400).json({error: 'invalid_song_tree'});
  db.getuser(req.authUserId, function(user, userError) {
    if (userError || !user) return res.status(userError ? 500 : 401).json({error: userError ? 'internal_error' : 'authentication_required'});
    function createSong(rootId, parentId) {
      db.addSong(songData.title, typeof songData.genre === 'string' ? songData.genre.slice(0, 80) : null,
        req.authUserId, user.username, user.profilePic,
        typeof songData.description === 'string' ? songData.description.slice(0, 2000) : '',
        songData.url, rootId, parentId, function(response, error) {
        if (error) return res.status(500).json({error: 'internal_error'});
        res.send(response);
      });
    }
    if (!songData.parentId) return createSong(null, null);
    db.getSongById(songData.parentId, function(parent, parentError) {
      if (parentError) return res.status(500).json({error: 'internal_error'});
      if (!parent) return res.status(404).json({error: 'parent_song_not_found'});
      if (songData.rootId && songData.rootId !== parent.rootId) return res.status(400).json({error: 'root_does_not_match_parent'});
      createSong(parent.rootId, parent.uuid);
    });
  });
})

server.get('/allSongs', function(req, res) {  //** MVP **//
  db.allSongs(function(data, error) {
    if (error) return res.status(500).json({error: 'internal_error'});
    res.send(data);
  });
})

server.post('/allSongSort', function(req, res) {
  var body = req.body || {};
  var allowedOrder = {like: true, forks: true, createdAt: true, title: true};
  var order = allowedOrder[body.order] ? body.order : 'forks';
  var page = Number(body.page);
  if (!isFinite(page) || Math.floor(page) !== page || page < 1 || page > 100000) return res.status(400).json({error: 'invalid_page'});
  var data = {songs: [], number: 0};
  db.allSongSort(order, page, function(songs, songError) {
    if (songError) return res.status(500).json({error: 'internal_error'});
    data.songs = songs;
    db.getNumSongs(function(number, countError) {
      if (countError) return res.status(500).json({error: 'internal_error'});
      data.number = number;
      res.send(data);
    })
  })
})

server.get('/numSongs', function(req, res) {
  db.getNumSongs(function(data, error) {
    if (error) return res.status(500).json({error: 'internal_error'});
    res.send(data);
  })
})

server.post('/tree', function(req, res) {       //** MVP **//
  var rootId = req.body && req.body.rootId;
  if (typeof rootId !== 'string' || !/^[A-Za-z0-9_-]{1,128}$/.test(rootId)) return res.status(400).json({error: 'invalid_root_id'});
  db.findSongsbyRoot(rootId, function(data, error) {
    if (error) return res.status(500).json({error: 'internal_error'});
    res.json(data);
  });
})

server.post('/mySongs', requireLegacyAuth, function(req, res) {   //** MVP **//
  db.mySongs(req.authUserId, function(data, error) {
    if (error) return res.status(500).json({error: 'internal_error'});
    res.send(data);
  })
})

server.post('/myForks', requireLegacyAuth, function(req, res) {  //** MVP **//
  db.myForks(req.authUserId, function(data, error) {
    if (error) return res.status(500).json({error: 'internal_error'});
    res.send(data);
  })
})

server.post('/myFavs', requireLegacyAuth, function(req, res) {
  db.myFavs(req.authUserId, function(data, error) {
    if (error) return res.status(500).json({error: 'internal_error'});
    res.send(data);
  })
})

server.post('/addFork', sameOrigin, requireLegacyAuth, function(req, res) { //** MVP **//
  var songId = req.body && req.body.songId;
  if (typeof songId !== 'string' || songId.length > 128 || !/^[A-Za-z0-9_-]+$/.test(songId)) return res.status(400).json({error: 'invalid_song_id'});
  withExistingSong(songId, res, function() {
    db.addFork(req.authUserId, songId, function(forkData, error) {
      if (error) return res.status(500).json({error: 'internal_error'});
      res.send('fork added');
    });
  });
})

server.post('/addFav', sameOrigin, requireLegacyAuth, function(req, res) {
  var songId = req.body && req.body.songId;
  if (typeof songId !== 'string' || songId.length > 128 || !/^[A-Za-z0-9_-]+$/.test(songId)) return res.status(400).json({error: 'invalid_song_id'});
  withExistingSong(songId, res, function() {
    db.addFav(req.authUserId, songId, function(data, error) {
      if (error) return res.status(500).json({error: 'internal_error'});
      res.send(data);
    });
  });
})

server.post('/myVotes', requireLegacyAuth, function(req, res) {
  db.myVotes(req.authUserId, function(data, error) {
    if (error) return res.status(500).json({error: 'internal_error'});
    res.send(data);
  })
})

server.post('/addVote', sameOrigin, requireLegacyAuth, function(req, res) {
  var vote = req.body && Number(req.body.vote);
  var songId = req.body && req.body.songId;
  if ((vote !== -1 && vote !== 0 && vote !== 1) || typeof songId !== 'string' || songId.length > 128 || !/^[A-Za-z0-9_-]+$/.test(songId)) return res.status(400).json({error: 'invalid_vote'});
  withExistingSong(songId, res, function() {
    db.addVote(vote, req.authUserId, songId, function(data, error) {
      if (error) return res.status(500).json({error: 'internal_error'});
      res.send(data);
    });
  });
})


/** END DB ROUTES **/


server.use('/', express.static(path.join(__dirname, '/build')));
server.use('/assets', express.static(path.join(__dirname, '/assets')));

server.get('*', function(req, res) {
  res.sendFile(path.join(__dirname, '/index.html'));
});

var port = process.env.PORT || 3000;
server.ready = Promise.all([db.ready, sessionStore.ready, nativeRateLimit.ready]).then(function() {
  return new Promise(function(resolve, reject) {
    var listener = server.listen(port, function() {
      console.log('listening on port', port);
      resolve(listener);
    });
    listener.once('error', reject);
  });
});
server.ready.catch(function(error) {
  console.error('SoundHub backend could not initialize:', error && error.message ? error.message : error);
  db.orm.close().then(function() { process.exitCode = 1; }, function() { process.exitCode = 1; });
});

module.exports = server;
