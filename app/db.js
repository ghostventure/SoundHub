//db interaction
'use strict';

var Sequelize = require('sequelize');
var path = require('path');
var orm;
if (process.env.DATABASE_URL) {
  orm = new Sequelize(process.env.DATABASE_URL);
} else if (process.env.NODE_ENV === 'production') {
  throw new Error('DATABASE_URL must be configured in production.');
} else {
  orm = new Sequelize('soundhub_dev', null, null, {
    dialect: 'sqlite',
    storage: path.join(__dirname, 'SoundHub.sqlite'),
    logging: false
  });
}
var bcrypt = require('bcrypt');
var promise = require('bluebird');
var compare = promise.promisify(bcrypt.compare);
var uuid = require('node-uuid');

/** SCHEMA **/

var SongNode = orm.define('songNodes', {
  title: { type: Sequelize.STRING, allowNull: false },
  like: { type: Sequelize.INTEGER, defaultValue: 0 },
  genre: { type: Sequelize.STRING, allowNull: true },
  forks: { type: Sequelize.INTEGER, defaultValue: 0 },
  author: { type: Sequelize.INTEGER, allowNull: false },
  authorName: { type: Sequelize.STRING, allowNull: true},
  authorPic: { type: Sequelize.STRING, allowNull: true},
  description: { type: Sequelize.STRING, defaultValue: '' },
  url: { type: Sequelize.STRING, allowNull: true },
  uuid: { type: Sequelize.STRING, allowNull: false},
  rootId: { type: Sequelize.STRING, allowNull: false },
  parentId: { type: Sequelize.STRING, allowNull: true }
});

var User = orm.define('users', {
  username: { type: Sequelize.STRING, allowNull: false, unique: 'users_username_unique' },
  password: { type: Sequelize.STRING, allowNull: false },
  email: { type: Sequelize.STRING, allowNull: true },
  profilePic: { type: Sequelize.STRING, defaultValue: 'https://s3-us-west-2.amazonaws.com/soundhub/a09c6b4f-d38d-45ea-a533-d923ee68b305_placeholder.jpg' }
});

// Optional public artist details live in their own table so existing user
// rows can gain profile metadata without a destructive users-table migration.
var UserProfileMetadata = orm.define('userProfileMetadata', {
  userId: { type: Sequelize.INTEGER, allowNull: false, unique: 'user_profile_metadata_user_unique' },
  email: { type: Sequelize.STRING(254), allowNull: false, defaultValue: '' },
  bio: { type: Sequelize.TEXT, allowNull: false, defaultValue: '' },
  location: { type: Sequelize.STRING(120), allowNull: false, defaultValue: '' },
  website: { type: Sequelize.STRING(2048), allowNull: false, defaultValue: '' }
});

// Define the join table which joins Users and 'forked' SongNodes
var Fork = orm.define('forks', {
  userId: { type: Sequelize.INTEGER, allowNull: false },
  songNodeId: { type: Sequelize.STRING, allowNull: false}
});

// Define the join table which joins Users and 'favorited' SongNodes
var Favorite = orm.define('favorites', {
  userId: { type: Sequelize.INTEGER, allowNull: false },
  songNodeId: { type: Sequelize.STRING, allowNull: false}
});

//Define the join table which joins Users and 'upvoted/downvoted' SongNodes
var Upvote = orm.define('upvotes', {
  userId: { type: Sequelize.INTEGER, allowNull: false },
  songNodeId: { type: Sequelize.STRING, allowNull: false},
  upvote: { type: Sequelize.INTEGER, allowNull: true }
})

// Expose initialization so the server can wait for all core tables before it
// accepts requests. Starting the listener before this promise settles caused
// first requests to race table creation on a cold database.
var ready = orm.sync();

/** AUTH FUNCTIONS **/

var login = function(username, password, callback) {
  var response = {};
  response.success = false;
  User.findOne({
    where: {
      username: username
    }
  }).then(function(user) {
    if (!user) {
      callback(response);
      return;
    }
    return compare(password, user.dataValues.password).then(function(matches) {
      // Keep the legacy web client's historical array response shape. The
      // v2 API's publicUser helper also accepts this shape.
      if (matches) response.user = [user];
      response.success = matches;
      callback(response);
    });
  }).catch(function(error) {
    callback(response, error);
  });
};

var signup = function(username, password, email, callback) {
  var response = {};
  var exists;
  User.findOne({
    where: {
      username: username
    }
  }).then(function(user) {
    exists = user;
  }).then(function() {
    if(exists === null) {
      return bcrypt.genSalt(10, function(err, salt) {
        if (err) {
          callback(response, err);
          return;
        }
        bcrypt.hash(password, salt, function(err, hash) {
          if (err) {
            callback(response, err);
            return;
          }
          User.create({
              username: username,
              password: hash,
              email: email
            }).then(function(userData) {
              response.userData = userData;
              response.success = true;
              callback(response);
            }).catch(function(createError) {
              if (createError && createError.name === 'SequelizeUniqueConstraintError') {
                response.success = false;
                callback(response);
              } else {
                callback(response, createError);
              }
            });
        });
      });
    } else {
      response.success = false;
      callback(response);
    }
  }).catch(function(error) { callback(response, error); });
};

var getuser = function(userId, callback) {
  User.findOne(
    {where: {id: userId}}
  )
  .then(function(data) {
    callback(data);
  }).catch(function(error) { callback(null, error); });
}

var getUserByUsername = function(username, callback) {
  User.findOne({where: {username: username}})
    .then(function(data) { callback(data); })
    .catch(function(error) { callback(null, error); });
};

var updateUsername = function(userId, newname, callback) {
  User.update({
    username: newname
  }, {
    where: {
      id: userId
    }
  })
  .then(function() {
    return SongNode.update(
    {authorName: newname}, 
    {where: {author: userId}}
    )
    .then(function(data) {
      callback(data);
    })
  }).catch(function(error) { callback(null, error); });
}

var updateImg = function(userId, imgUrl, callback) {
  User.update({
    profilePic: imgUrl
  }, {
    where: {
      id: userId
    }
  })
  .then(function() {
    return SongNode.update(
      {authorPic: imgUrl},
      {where: {author: userId}}
    )
    .then(function(data) {
      callback(data);
    })
  }).catch(function(error) { callback(null, error); });
}

var updatePassword = function(userId, newPass, callback) {
  return bcrypt.genSalt(10, function(err, salt) {
    if (err) {
      callback(null, err);
      return;
    }
    bcrypt.hash(newPass, salt, function(err, hash) {
      if (err) {
        callback(null, err);
        return;
      }
      User.update({
        password: hash
      }, {
        where: {
          id: userId
        }
      })
      .then(function(data) {
        callback(data);
      }).catch(function(error) { callback(null, error); });
    })
  })
}


exports.orm = orm; //so testing suite can sync/drop test.sqlite
exports.ready = ready;
exports.login = login;
exports.signup = signup;
exports.getuser = getuser;
exports.getUserByUsername = getUserByUsername;
exports.updateUsername = updateUsername;
exports.updateImg = updateImg;
exports.updatePassword = updatePassword;


/** INSERT/QUERY FUNCTIONS **/


var addSong = function(title, genre, author, authorName, authorPic, description, url, rootId, parentId, callback) {
  var guid = uuid.v4();
  rootId = rootId || guid;
  parentId = parentId || null;
  ready.then(function() {
    return SongNode.create({
      title: title,
      genre: genre,
      author: author,
      authorName: authorName,
      authorPic: authorPic,
      description: description,
      url: url,
      uuid: guid,
      rootId: rootId,
      parentId: parentId
    });
  }).then(function(song) {
    callback(song);
  }).catch(function(error) { callback(null, error); });
};

var allSongs = function(callback) {
  SongNode.findAll({
  })
  .then(function(data) {
    var songs = songCompiler(data);
    callback(songs);
  }).catch(function(error) { callback(null, error); });
};

var getSongById = function(songId, callback) {
  SongNode.findOne({
    where: {uuid: songId}
  }).then(function(song) {
    callback(song);
  }).catch(function(error) { callback(null, error); });
};

var allSongSort = function(order, page, callback) {
  SongNode.findAll({
    offset: (page-1) * 24,
    limit: 24,
    order: 'songNodes.' + order + ' DESC',
  }).then(function(data) {
    callback(data);
  }).catch(function(error) { callback(null, error); });
}

var searchSongs = function(term, order, page, callback) {
  var pattern = '%' + term + '%';
  SongNode.findAndCountAll({
    where: {
      $or: [
        {title: {$like: pattern}},
        {genre: {$like: pattern}},
        {authorName: {$like: pattern}}
      ]
    },
    offset: (page - 1) * 24,
    limit: 24,
    order: 'songNodes.' + order + ' DESC'
  }).then(function(result) {
    callback({songs: songCompiler(result.rows), number: result.count});
  }).catch(function(error) { callback(null, error); });
};

var getNumSongs = function(callback) {
  orm.query('select count(*) from songNodes')
  .then(function(data) {
    var copy = data.slice(0,1);
    var count = copy[0][0]['count(*)'];
    callback(count);
  }).catch(function(error) { callback(null, error); });
}

var findSongsbyRoot = function(rootNodeId, callback) {
  SongNode.findAll({
  where: {
      rootId: rootNodeId
    }
  })
  .then(function(data) {
    var treeNodes = songCompiler(data);
    callback(treeNodes);
  }).catch(function(error) { callback(null, error); });
};

var mySongs = function(userID, callback) {
  SongNode.findAll({
    where: {
      author: userID
    }
  })
  .then(function(data) {
    var mySongs = songCompiler(data);
    callback(mySongs);
  }).catch(function(error) { callback(null, error); });
};

var myForks = function(userId, callback) {
  orm.query(
    'select distinct songNodes.title, songNodes.author, songNodes.authorName, songNodes.authorPic, songNodes.uuid, songNodes.genre, songNodes.description, songNodes.like, songNodes.forks, songNodes.parentId, songNodes.rootId, songNodes.url from ' +
    'forks inner join songNodes on forks.songNodeId = songNodes.uuid where forks.userId = :userId;',
    {replacements: {userId: userId}}
  ).then(function(data) {
    callback(data.slice(0, (data.length - 1))[0]);
  }).catch(function(error) { callback(null, error); });
};

var addFork = function(userId, songNodeId, callback) {
  Fork.findOrCreate({
    where: {
      userId: userId,
      songNodeId: songNodeId
    }
  }).then(function(result) {
    var forkData = result[0];
    if (!result[1]) return callback(forkData);
    return SongNode.update(
      {
        forks: Sequelize.literal('forks +1')
      },
      {
        where: {
          uuid: songNodeId
        }
      }
    ).then(function() { callback(forkData); });
  }).catch(function(error) { callback(null, error); });
};

var myFavs = function(userId, callback) {  //I AM NOT MVP
  orm.query(
    'select distinct songNodes.title, songNodes.author, songNodes.authorName, songNodes.authorPic, songNodes.uuid, songNodes.genre, songNodes.description, songNodes.like, songNodes.forks, songNodes.parentId, songNodes.rootId, songNodes.url from ' +
    'favorites join songNodes on favorites.songNodeId = songNodes.uuid where favorites.userId = :userId;',
    {replacements: {userId: userId}}
  ).then(function(data) {
    callback(data.slice(0, (data.length - 1))[0]);
  }).catch(function(error) { callback(null, error); });
};

var addFav = function(userId, songNodeId, callback) {
  Favorite.findOrCreate({
    where: {
      userId: userId,
      songNodeId: songNodeId
    }
  })
  .then(function(forkData) {
    callback(forkData);
  }).catch(function(error) { callback(null, error); });
};

var removeFav = function(userId, songNodeId, callback) {
  Favorite.destroy({
    where: {
      userId: userId,
      songNodeId: songNodeId
    }
  }).then(function(count) {
    callback({removed: count > 0});
  }).catch(function(error) { callback(null, error); });
};

var myVotes = function(userId, callback) {
  orm.query(
    'select distinct songNodes.title, songNodes.author, songNodes.authorName, songNodes.authorPic, songNodes.uuid, songNodes.genre, songNodes.description, songNodes.like, upvotes.upvote, songNodes.forks, songNodes.parentId, songNodes.rootId, songNodes.url from ' +
    'upvotes join songNodes on upvotes.songNodeId = songNodes.uuid where upvotes.userId = :userId;',
    {replacements: {userId: userId}}
  ).then(function(data) {
    callback(data.slice(0, (data.length - 1))[0]);
  }).catch(function(error) { callback(null, error); });
};

var addVote = function(voteVal, userId, songNodeId, callback) {
  Upvote.findOrCreate({
    where: {
      userId: userId,
      songNodeId: songNodeId
    }
  }).then(function() {
    return Upvote.update({
      upvote: voteVal
    }, {
      where: {
        userId: userId,
        songNodeId: songNodeId
      }
    });
  }).then(function(result) {
    return updateVotes(songNodeId).then(function() { callback(result); });
  }).catch(function(error) { callback(null, error); });
};


//*************************EXPORTS**************************//

exports.addSong = addSong;
exports.allSongs = allSongs;
exports.getSongById = getSongById;
exports.allSongSort = allSongSort;
exports.searchSongs = searchSongs;
exports.getNumSongs = getNumSongs;
exports.findSongsbyRoot = findSongsbyRoot;
exports.mySongs = mySongs;
exports.myForks = myForks;
exports.addFork = addFork;
exports.myFavs = myFavs;
exports.addFav = addFav;
exports.removeFav = removeFav;
exports.myVotes = myVotes;
exports.addVote = addVote;
exports.getProfileMetadata = getProfileMetadata;
exports.updateProfileMetadata = updateProfileMetadata;



//*********************HELPER FUNCTIONS**********************//


/* UPDATE SONG WITH LIKES TOTAL AFTER LIKE */
var updateVotes = function(songNodeId) {
  return Upvote.findAll({
    where: {
      songNodeId: songNodeId
    }
  })
  .then(function(data){
    var voteSum = 0;
    for (var x in data) {
      voteSum += data[x].dataValues.upvote
    }
    return SongNode.update({
        like: voteSum
      }, {
        where: { 
          uuid: songNodeId
        }
      }
    );
  });
}

/* COMPILE/CLEAN QUERIED SONGS */
var songCompiler = function(data) {
  var songs = [];
  for (var i = 0; i < data.length; i++) {
    songs.push(data[i].get({plain: true}));
  }
  return songs;
}

/* BUILD TREE FROM FLATTENED ARRAY */

//this should be optimized, currently O(n^2)
var treeify = function(nodesArray) {
  var tree;
  //determine root node
  for (var i = 0, j = nodesArray.length; i < j; i++) {
    nodesArray[i].children = [];
    if (!tree) {
      if (nodesArray[i].parentId === null) {
        tree = nodesArray[i];
      }
    }
  }
  //recursively build and traverse tree
  function depthFirstFill(node) {
    if(node) {
      for (var i = 0; i < nodesArray.length; i++) {
        if (nodesArray[i].parentId === node.uuid) {
          node.children.push(nodesArray[i]);
        }
      }
      for (var i = 0; i < node.children.length; i++) {
        depthFirstFill(node.children[i]);
      }
    }
  }
  depthFirstFill(tree);
  return tree;
};

exports.treeify = treeify

function profileMetadataValues(record) {
  var value = record && (record.dataValues || record);
  return {
    email: value && value.email || '',
    bio: value && value.bio || '',
    location: value && value.location || '',
    website: value && value.website || ''
  };
}

function getProfileMetadata(userId, callback) {
  UserProfileMetadata.findOne({where: {userId: userId}})
    .then(function(record) { callback(profileMetadataValues(record)); })
    .catch(function(error) { callback(null, error); });
}

function updateProfileMetadata(userId, metadata, callback) {
  var values = {
    email: metadata.email,
    bio: metadata.bio,
    location: metadata.location,
    website: metadata.website
  };
  UserProfileMetadata.findOrCreate({
    where: {userId: userId},
    defaults: Object.assign({userId: userId}, values)
  }).then(function(result) {
    return result[0].update(values);
  }).then(function(record) {
    callback(profileMetadataValues(record));
  }).catch(function(error) { callback(null, error); });
}
