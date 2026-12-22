'use strict';

// Sequelize-backed express-session store. Sessions are shared by every app
// process using the configured DATABASE_URL and survive process restarts.
var session = require('express-session');
var Sequelize = require('sequelize');
var db = require('./db');
var orm = db.orm;
var Session = orm.define('nativeSessions', {
  sid: {type: Sequelize.STRING(128), primaryKey: true},
  expiresAt: {type: Sequelize.DATE, allowNull: false},
  data: {type: Sequelize.TEXT, allowNull: false}
}, {
  tableName: 'nativeSessions',
  timestamps: false
});

function callbackError(callback, error) {
  if (callback) callback(error);
}

function SequelizeSessionStore(options) {
  session.Store.call(this);
  options = options || {};
  this.defaultMaxAge = options.defaultMaxAge || 7 * 24 * 60 * 60 * 1000;
  this.ready = Promise.resolve(db.ready).then(function() { return Session.sync(); });
  this.cleanupTimer = setInterval(function() {
    Session.destroy({where: {expiresAt: {$lt: new Date()}}}).catch(function(error) {
      console.error('session cleanup failed:', error.message);
    });
  }, 60 * 60 * 1000);
  if (this.cleanupTimer.unref) this.cleanupTimer.unref();
}

SequelizeSessionStore.prototype = Object.create(session.Store.prototype);
SequelizeSessionStore.prototype.constructor = SequelizeSessionStore;

SequelizeSessionStore.prototype.get = function(sid, callback) {
  this.ready.then(function() {
    return Session.findOne({where: {sid: sid}});
  }).then(function(record) {
    if (!record) return callback(null, null);
    if (record.expiresAt <= new Date()) {
      return record.destroy().then(function() { callback(null, null); });
    }
    var value;
    try { value = JSON.parse(record.data); }
    catch (error) { return record.destroy().then(function() { callback(null, null); }); }
    callback(null, value);
  }).catch(function(error) { callbackError(callback, error); });
};

SequelizeSessionStore.prototype.set = function(sid, value, callback) {
  var cookie = value && value.cookie;
  var expiresAt = cookie && cookie.expires ? new Date(cookie.expires) : new Date(Date.now() + this.defaultMaxAge);
  var serialized;
  try { serialized = JSON.stringify(value); }
  catch (error) { return callbackError(callback, error); }
  this.ready.then(function() {
    return Session.findOrCreate({where: {sid: sid}, defaults: {expiresAt: expiresAt, data: serialized}});
  }).then(function(result) {
    return result[0].updateAttributes({expiresAt: expiresAt, data: serialized});
  }).then(function() { if (callback) callback(null); })
    .catch(function(error) { callbackError(callback, error); });
};

SequelizeSessionStore.prototype.destroy = function(sid, callback) {
  this.ready.then(function() { return Session.destroy({where: {sid: sid}}); })
    .then(function() { if (callback) callback(null); })
    .catch(function(error) { callbackError(callback, error); });
};

SequelizeSessionStore.prototype.touch = function(sid, value, callback) {
  var cookie = value && value.cookie;
  var expiresAt = cookie && cookie.expires ? new Date(cookie.expires) : new Date(Date.now() + this.defaultMaxAge);
  this.ready.then(function() { return Session.update({expiresAt: expiresAt}, {where: {sid: sid}}); })
    .then(function() { if (callback) callback(null); })
    .catch(function(error) { callbackError(callback, error); });
};

module.exports = SequelizeSessionStore;
