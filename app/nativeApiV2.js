'use strict';

var express = require('express');
var db = require('./db.js');
var nativeRateLimit = require('./nativeRateLimit');
var router = express.Router();
var PAGE_SIZE = 24;
var AUTH_WINDOW_MS = 15 * 60 * 1000;
var AUTH_WINDOW_LIMIT = 12;
var SORT_KEYS = {
  mostLiked: 'like',
  mostBranched: 'forks',
  newest: 'createdAt',
  title: 'title'
};

function publicUser(value) {
  var user = value && (value.dataValues || value);
  if (Array.isArray(user)) user = user[0] && (user[0].dataValues || user[0]);
  if (!user) return null;
  return {
    id: user.id,
    username: user.username,
    email: user.email || null,
    profilePic: user.profilePic || null
  };
}

function plain(value) {
  return value && typeof value.get === 'function' ? value.get({plain: true}) : (value && value.dataValues) || value;
}

function publicSong(value) {
  var song = plain(value);
  if (!song) return null;
  return {
    uuid: song.uuid,
    title: song.title,
    genre: song.genre || null,
    author: song.author,
    authorName: song.authorName || null,
    authorPic: song.authorPic || null,
    description: song.description || '',
    url: song.url || null,
    like: song.like || 0,
    forks: song.forks || 0,
    rootId: song.rootId,
    parentId: song.parentId || null
  };
}

function publicSongs(values) {
  return (values || []).map(publicSong).filter(Boolean);
}

function requireSongExists(songId, res, callback) {
  invoke('getSongById', [songId], function(song, error) {
    if (error) return fail(res, error);
    if (!song) return res.status(404).json({error: 'song_not_found'});
    callback(song);
  });
}

function fail(res, error) {
  console.error('native api v2 request failed:', error && error.message ? error.message : error);
  return res.status(500).json({error: 'internal_error'});
}

function validUsername(value) {
  return typeof value === 'string' && /^[A-Za-z0-9_]{1,20}$/.test(value);
}

function validPassword(value) {
  return typeof value === 'string' && value.length >= 8 && value.length <= 64;
}

function validSongID(value) {
  return typeof value === 'string' && value.length > 0 && value.length <= 128 && /^[A-Za-z0-9_-]+$/.test(value);
}

function requireAuth(req, res, next) {
  var userId = req.session && Number(req.session.userId);
  if (!isPositiveInteger(userId)) return res.status(401).json({error: 'authentication_required'});
  req.nativeUserId = userId;
  next();
}

function sameOrigin(req, res, next) {
  var origin = req.get('origin');
  if (!origin) return next(); // Native clients do not send a browser Origin header.
  var expected = req.protocol + '://' + req.get('host');
  if (origin !== expected) return res.status(403).json({error: 'origin_not_allowed'});
  next();
}

function limitAuthenticationAttempts(req, res, next) {
  var now = Date.now();
  var address = req.ip || (req.connection && req.connection.remoteAddress) || 'unknown';
  nativeRateLimit.consume(address, now, AUTH_WINDOW_MS, function(error, count) {
    if (error) {
      console.error('shared auth rate limit unavailable:', error.message);
      return res.status(503).json({error: 'authentication_temporarily_unavailable'});
    }
    if (count > AUTH_WINDOW_LIMIT) return res.status(429).json({error: 'too_many_attempts'});
    next();
  });
}

function isPositiveInteger(value) {
  return typeof value === 'number' && isFinite(value) && Math.floor(value) === value && value > 0;
}

function invoke(method, args, callback) {
  try {
    db[method].apply(db, args.concat([callback]));
  } catch (error) {
    callback(null, error);
  }
}

function establishSession(req, res, user) {
  var safeUser = publicUser(user);
  if (!safeUser || !isPositiveInteger(Number(safeUser.id))) {
    return res.status(401).json({error: 'invalid_credentials'});
  }
  req.session.regenerate(function(error) {
    if (error) return fail(res, error);
    req.session.userId = Number(safeUser.id);
    req.session.save(function(saveError) {
      if (saveError) return fail(res, saveError);
      res.json({user: safeUser});
    });
  });
}

router.post('/auth/signup', sameOrigin, limitAuthenticationAttempts, function(req, res) {
  var username = req.body && req.body.username;
  var password = req.body && req.body.password;
  var email = req.body && req.body.email;
  if (!validUsername(username) || !validPassword(password)) {
    return res.status(400).json({error: 'invalid_signup'});
  }
  if (email != null && (typeof email !== 'string' || email.length > 254)) {
    return res.status(400).json({error: 'invalid_email'});
  }
  invoke('signup', [username, password, email || null], function(result, error) {
    if (error) return fail(res, error);
    if (!result || !result.success) return res.status(409).json({error: 'username_unavailable'});
    establishSession(req, res, result.userData);
  });
});

router.post('/auth/login', sameOrigin, limitAuthenticationAttempts, function(req, res) {
  var username = req.body && req.body.username;
  var password = req.body && req.body.password;
  if (typeof username !== 'string' || username.length < 1 || username.length > 20 ||
      typeof password !== 'string' || password.length < 1 || password.length > 64) {
    return res.status(400).json({error: 'invalid_credentials'});
  }
  invoke('login', [username, password], function(result, error) {
    if (error) return fail(res, error);
    if (!result || !result.success) return res.status(401).json({error: 'invalid_credentials'});
    establishSession(req, res, result.user);
  });
});

router.post('/auth/logout', sameOrigin, function(req, res) {
  if (!req.session) return res.status(204).end();
  req.session.destroy(function(error) {
    if (error) return fail(res, error);
    res.clearCookie('connect.sid', {httpOnly: true, secure: process.env.NODE_ENV === 'production'});
    res.status(204).end();
  });
});

router.get('/me', requireAuth, function(req, res) {
  invoke('getuser', [req.nativeUserId], function(user, error) {
    if (error) return fail(res, error);
    var safeUser = publicUser(user);
    if (!safeUser) return res.status(401).json({error: 'authentication_required'});
    res.json({user: safeUser});
  });
});

router.get('/me/profile/metadata', requireAuth, function(req, res) {
  invoke('getProfileMetadata', [req.nativeUserId], function(profile, error) {
    if (error) return fail(res, error);
    res.set('Cache-Control', 'no-store');
    res.json({profile: profile || {email: '', bio: '', location: '', website: ''}});
  });
});

router.put('/me/profile/metadata', sameOrigin, requireAuth, function(req, res) {
  var body = req.body || {};
  var email = typeof body.email === 'string' ? body.email.trim() : null;
  var bio = typeof body.bio === 'string' ? body.bio.trim() : null;
  var location = typeof body.location === 'string' ? body.location.trim() : null;
  var website = typeof body.website === 'string' ? body.website.trim() : null;
  if (email == null || email.length > 254 || (email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) ||
      bio == null || bio.length > 500 || location == null || location.length > 120 ||
      website == null || website.length > 2048) {
    return res.status(400).json({error: 'invalid_profile_metadata'});
  }
  if (website) {
    var parsedWebsite;
    try { parsedWebsite = new URL(website); } catch (error) { return res.status(400).json({error: 'invalid_profile_website'}); }
    if (parsedWebsite.protocol !== 'https:' || !parsedWebsite.hostname ||
        parsedWebsite.username || parsedWebsite.password) {
      return res.status(400).json({error: 'invalid_profile_website'});
    }
  }
  invoke('updateProfileMetadata', [req.nativeUserId, {email: email, bio: bio, location: location, website: website}],
    function(profile, error) {
      if (error) return fail(res, error);
      res.set('Cache-Control', 'no-store');
      res.json({profile: profile});
    });
});

router.get('/songs', function(req, res) {
  var page = Number(req.query.page || 1);
  var requestedSort = req.query.sort;
  var sort = Object.prototype.hasOwnProperty.call(SORT_KEYS, requestedSort) ? requestedSort : 'mostBranched';
  var query = typeof req.query.q === 'string' ? req.query.q.trim() : '';
  if (!isPositiveInteger(page) || page > 100000) {
    return res.status(400).json({error: 'invalid_page'});
  }
  if (query.length > 100) return res.status(400).json({error: 'search_too_long'});
  if (query) {
    return invoke('searchSongs', [query, SORT_KEYS[sort], page], function(result, error) {
      if (error) return fail(res, error);
      result = result || {};
      res.json({songs: publicSongs(result.songs), number: Number(result.number) || 0, page: page, pageSize: PAGE_SIZE});
    });
  }
  invoke('allSongSort', [SORT_KEYS[sort], page], function(songs, error) {
    if (error) return fail(res, error);
    invoke('getNumSongs', [], function(number, countError) {
      if (countError) return fail(res, countError);
      res.json({songs: publicSongs(songs), number: Number(number) || 0, page: page, pageSize: PAGE_SIZE});
    });
  });
});

router.get('/songs/:rootId/tree', function(req, res) {
  if (!validSongID(req.params.rootId)) return res.status(400).json({error: 'invalid_root_id'});
  invoke('findSongsbyRoot', [req.params.rootId], function(songs, error) {
    if (error) return fail(res, error);
    res.json(publicSongs(songs));
  });
});

router.get('/me/songs', requireAuth, function(req, res) {
  invoke('mySongs', [req.nativeUserId], function(songs, error) {
    if (error) return fail(res, error);
    res.json(publicSongs(songs));
  });
});

router.get('/me/branches', requireAuth, function(req, res) {
  invoke('myForks', [req.nativeUserId], function(songs, error) {
    if (error) return fail(res, error);
    res.json(publicSongs(songs));
  });
});

router.get('/me/favorites', requireAuth, function(req, res) {
  invoke('myFavs', [req.nativeUserId], function(songs, error) {
    if (error) return fail(res, error);
    res.json(publicSongs(songs));
  });
});

router.get('/me/votes', requireAuth, function(req, res) {
  invoke('myVotes', [req.nativeUserId], function(songs, error) {
    if (error) return fail(res, error);
    res.json(publicSongs(songs).map(function(song, index) {
      var source = plain(songs[index]) || {};
      song.vote = Number(source.upvote) || 0;
      return song;
    }));
  });
});

router.post('/songs', sameOrigin, requireAuth, function(req, res) {
  var body = req.body || {};
  var title = typeof body.title === 'string' ? body.title.trim() : '';
  var genre = typeof body.genre === 'string' ? body.genre.trim().slice(0, 80) : '';
  var description = typeof body.description === 'string' ? body.description.trim().slice(0, 2000) : '';
  var mediaURL = body.url == null ? null : body.url;
  var parentId = body.parentId == null ? null : body.parentId;
  var requestedRootId = body.rootId == null ? null : body.rootId;
  if (!/^[A-Za-z0-9 ]{3,15}$/.test(title)) return res.status(400).json({error: 'invalid_title'});
  if (mediaURL != null && (typeof mediaURL !== 'string' || mediaURL.length > 2048 || !/^https:\/\//i.test(mediaURL))) {
    return res.status(400).json({error: 'invalid_media_url'});
  }
  if (parentId != null && !validSongID(parentId)) return res.status(400).json({error: 'invalid_parent_id'});
  if (requestedRootId != null && !validSongID(requestedRootId)) return res.status(400).json({error: 'invalid_root_id'});
  invoke('getuser', [req.nativeUserId], function(user, userError) {
    if (userError) return fail(res, userError);
    var account = plain(user);
    if (!account) return res.status(401).json({error: 'authentication_required'});
    function createSong(rootId) {
      invoke('addSong', [title, genre || null, req.nativeUserId, account.username,
        account.profilePic || null, description, mediaURL, rootId, parentId], function(song, songError) {
      if (songError) return fail(res, songError);
      res.status(201).json({song: publicSong(song)});
      });
    }
    if (!parentId) return createSong(null);
    invoke('getSongById', [parentId], function(parent, parentError) {
      if (parentError) return fail(res, parentError);
      var parentSong = plain(parent);
      if (!parentSong) return res.status(404).json({error: 'parent_song_not_found'});
      if (requestedRootId && requestedRootId !== parentSong.rootId) {
        return res.status(400).json({error: 'root_does_not_match_parent'});
      }
      createSong(parentSong.rootId);
    });
  });
});

router.post('/me/favorites', sameOrigin, requireAuth, function(req, res) {
  var songId = req.body && req.body.songId;
  if (!validSongID(songId)) return res.status(400).json({error: 'invalid_song_id'});
  requireSongExists(songId, res, function() {
    invoke('addFav', [req.nativeUserId, songId], function(result, error) {
      if (error) return fail(res, error);
      res.status(200).json({success: true});
    });
  });
});

router.delete('/me/favorites/:songId', sameOrigin, requireAuth, function(req, res) {
  if (!validSongID(req.params.songId)) return res.status(400).json({error: 'invalid_song_id'});
  invoke('removeFav', [req.nativeUserId, req.params.songId], function(result, error) {
    if (error) return fail(res, error);
    res.status(204).end();
  });
});

router.post('/me/votes', sameOrigin, requireAuth, function(req, res) {
  var songId = req.body && req.body.songId;
  var vote = req.body && Number(req.body.vote);
  if (!validSongID(songId) || (vote !== -1 && vote !== 0 && vote !== 1)) {
    return res.status(400).json({error: 'invalid_vote'});
  }
  requireSongExists(songId, res, function() {
    invoke('addVote', [vote, req.nativeUserId, songId], function(result, error) {
      if (error) return fail(res, error);
      res.json({success: true});
    });
  });
});

router.post('/me/branches', sameOrigin, requireAuth, function(req, res) {
  var songId = req.body && req.body.songId;
  if (!validSongID(songId)) return res.status(400).json({error: 'invalid_song_id'});
  requireSongExists(songId, res, function() {
    invoke('addFork', [req.nativeUserId, songId], function(result, error) {
      if (error) return fail(res, error);
      res.status(201).json({success: true});
    });
  });
});

router.put('/me/profile', sameOrigin, requireAuth, function(req, res) {
  var body = req.body || {};
  var nextName = body.username;
  var imageURL = body.profilePic;
  if (nextName !== undefined && !validUsername(nextName)) return res.status(400).json({error: 'invalid_username'});
  if (imageURL !== undefined && imageURL !== null) {
    if (typeof imageURL !== 'string' || imageURL.length > 2048 || !/^https:\/\//i.test(imageURL)) {
      return res.status(400).json({error: 'invalid_profile_image'});
    }
  }
  function updateImage() {
    if (imageURL === undefined) return loadUser();
    invoke('updateImg', [req.nativeUserId, imageURL], function(result, error) {
      if (error) return fail(res, error);
      loadUser();
    });
  }
  function loadUser() {
    invoke('getuser', [req.nativeUserId], function(user, error) {
      if (error) return fail(res, error);
      var safeUser = publicUser(user);
      if (!safeUser) return res.status(404).json({error: 'user_not_found'});
      res.json({user: safeUser});
    });
  }
  if (nextName !== undefined) {
    invoke('getUserByUsername', [nextName], function(existingUser, lookupError) {
      if (lookupError) return fail(res, lookupError);
      var existing = plain(existingUser);
      if (existing && Number(existing.id) !== req.nativeUserId) {
        return res.status(409).json({error: 'username_unavailable'});
      }
      invoke('updateUsername', [req.nativeUserId, nextName], function(result, error) {
        if (error) return fail(res, error);
        req.session.username = nextName;
        updateImage();
      });
    });
  } else {
    updateImage();
  }
});

router.put('/me/password', sameOrigin, limitAuthenticationAttempts, requireAuth, function(req, res) {
  var currentPassword = req.body && req.body.currentPassword;
  var newPassword = req.body && req.body.newPassword;
  if (typeof currentPassword !== 'string' || currentPassword.length < 1 || currentPassword.length > 64 ||
      !validPassword(newPassword)) {
    return res.status(400).json({error: 'invalid_password'});
  }
  invoke('getuser', [req.nativeUserId], function(user, userError) {
    if (userError) return fail(res, userError);
    var account = plain(user);
    if (!account) return res.status(401).json({error: 'authentication_required'});
    invoke('login', [account.username, currentPassword], function(result, loginError) {
      if (loginError) return fail(res, loginError);
      var verifiedUser = result && result.success && publicUser(result.user);
      if (!verifiedUser || Number(verifiedUser.id) !== req.nativeUserId) {
        return res.status(401).json({error: 'current_password_incorrect'});
      }
      invoke('updatePassword', [req.nativeUserId, newPassword], function(updated, updateError) {
        if (updateError) return fail(res, updateError);
        res.json({success: true});
      });
    });
  });
});

module.exports = router;
