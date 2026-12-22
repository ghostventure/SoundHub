'use strict';

// Database-backed fixed-window counter shared by service workers. Limits are
// fail-closed when the backing database is unavailable.
var crypto = require('crypto');
var Sequelize = require('sequelize');
var db = require('./db');
var orm = db.orm;
var RateLimit = orm.define('nativeAuthLimits', {
  bucket: {type: Sequelize.STRING(64), primaryKey: true},
  hits: {type: Sequelize.INTEGER, allowNull: false, defaultValue: 0},
  expiresAt: {type: Sequelize.DATE, allowNull: false}
}, {tableName: 'nativeAuthLimits', timestamps: false});
var ready = Promise.resolve(db.ready).then(function() { return RateLimit.sync(); });
exports.ready = ready;
var nextCleanupAt = 0;

exports.consume = function(address, now, windowMs, callback) {
  var windowStart = Math.floor(now / windowMs) * windowMs;
  var digest = crypto.createHash('sha256').update(String(address) + ':' + String(windowStart)).digest('hex');
  var expiresAt = new Date(windowStart + windowMs);
  ready.then(function() {
    return RateLimit.findOrCreate({
      where: {bucket: digest},
      defaults: {hits: 0, expiresAt: expiresAt}
    });
  }).then(function(result) {
    var counter = result[0];
    return counter.increment('hits', {by: 1}).then(function() { return counter.reload(); });
  }).then(function(counter) {
    if (now >= nextCleanupAt) {
      nextCleanupAt = now + 10 * 60 * 1000;
      RateLimit.destroy({where: {expiresAt: {$lt: new Date(now)}}}).catch(function(error) {
        console.error('auth limit cleanup failed:', error.message);
      });
    }
    callback(null, counter.hits);
  }).catch(function(error) { callback(error); });
};
