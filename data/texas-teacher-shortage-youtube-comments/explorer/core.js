/* Data explorer logic. compute() is pure (no DOM) so it can be tested in Node. */
(function (root) {
  'use strict';

  function median(values) {
    if (!values.length) return null;
    var s = values.slice().sort(function (a, b) { return a - b; });
    var m = s.length >> 1;
    return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2;
  }
  function mean(values) {
    if (!values.length) return null;
    var t = 0;
    for (var i = 0; i < values.length; i++) t += values[i];
    return t / values.length;
  }
  function sum(values) {
    var t = 0;
    for (var i = 0; i < values.length; i++) t += values[i];
    return t;
  }
  function monthList(fromMonth, toMonth) {
    var out = [];
    var y = +fromMonth.slice(0, 4), m = +fromMonth.slice(5, 7);
    var ey = +toMonth.slice(0, 4), em = +toMonth.slice(5, 7);
    while (y < ey || (y === ey && m <= em)) {
      out.push(y + '-' + (m < 10 ? '0' : '') + m);
      m++;
      if (m === 13) { m = 1; y++; }
    }
    return out;
  }
  // buckets: [{label, min, max}] with max = null for open-ended.
  function histogram(values, buckets) {
    var counts = buckets.map(function () { return 0; });
    values.forEach(function (v) {
      for (var i = 0; i < buckets.length; i++) {
        var b = buckets[i];
        if (v >= b.min && (b.max === null || v <= b.max)) { counts[i]++; break; }
      }
    });
    return { labels: buckets.map(function (b) { return b.label; }), counts: counts };
  }

  var COMMENTS_PER_VIDEO = [
    { label: '0', min: 0, max: 0 }, { label: '1', min: 1, max: 1 }, { label: '2-5', min: 2, max: 5 },
    { label: '6-20', min: 6, max: 20 }, { label: '21-100', min: 21, max: 100 },
    { label: '101-1,000', min: 101, max: 1000 }, { label: '1,001+', min: 1001, max: null }];
  var LIKES = [
    { label: '0', min: 0, max: 0 }, { label: '1', min: 1, max: 1 }, { label: '2', min: 2, max: 2 },
    { label: '3-5', min: 3, max: 5 }, { label: '6-10', min: 6, max: 10 },
    { label: '11-50', min: 11, max: 50 }, { label: '51+', min: 51, max: null }];
  var LENGTH = [
    { label: '0-50', min: 0, max: 50 }, { label: '51-100', min: 51, max: 100 },
    { label: '101-250', min: 101, max: 250 }, { label: '251-500', min: 251, max: 500 },
    { label: '501-1,000', min: 501, max: 1000 }, { label: '1,001+', min: 1001, max: null }];
  var AUTHOR_COUNTS = [
    { label: '1', min: 1, max: 1 }, { label: '2-5', min: 2, max: 5 },
    { label: '6-20', min: 6, max: 20 }, { label: '21+', min: 21, max: null }];

  /* f: {topics: [..], evenOnly, includeReplies, cFrom, cTo, pFrom, pTo}
     Dates are 'YYYY-MM-DD' strings and compare as strings. */
  function compute(data, f) {
    var V = data.videos, R = data.rows, n = R.v.length;
    var topics = {};
    f.topics.forEach(function (t) { topics[t] = true; });
    var vOK = V.map(function (v) {
      return !!topics[v.topic] && (!f.evenOnly || v.even) && v.pub >= f.pFrom && v.pub <= f.pTo;
    });
    var per = V.map(function () { return { c: 0, r: 0, likes: 0 }; });
    var monthTop = {}, monthRep = {};
    var likes = [], lens = [], authorCounts = new Map();
    var unknownAuthor = 0, topLevel = 0, replies = 0, dMin = null, dMax = null;

    for (var i = 0; i < n; i++) {
      var vi = R.v[i];
      if (!vOK[vi]) continue;
      var isReply = R.r[i] === 1;
      if (isReply && !f.includeReplies) continue;
      var d = R.d[i];
      if (d < f.cFrom || d > f.cTo) continue;
      var month = d.slice(0, 7);
      if (isReply) { replies++; per[vi].r++; monthRep[month] = (monthRep[month] || 0) + 1; }
      else { topLevel++; per[vi].c++; monthTop[month] = (monthTop[month] || 0) + 1; }
      per[vi].likes += R.l[i];
      likes.push(R.l[i]);
      lens.push(R.n[i]);
      var a = R.a[i];
      if (a < 0) unknownAuthor++; else authorCounts.set(a, (authorCounts.get(a) || 0) + 1);
      if (dMin === null || d < dMin) dMin = d;
      if (dMax === null || d > dMax) dMax = d;
    }

    var videoRows = [], channelMap = {}, pubMonth = {}, breakdown = {};
    var perVideoTotals = [], videosWithComments = 0, disabled = 0;
    for (var j = 0; j < V.length; j++) {
      if (!vOK[j]) continue;
      var v = V[j], p = per[j], total = p.c + p.r;
      videoRows.push({
        id: v.id, title: v.title, channel: v.channel, pub: v.pub, topic: v.topic, even: v.even,
        views: v.views, reported: v.reported, status: v.status,
        comments: p.c, replies: p.r, likes: p.likes });
      var ch = channelMap[v.channel] || (channelMap[v.channel] = { channel: v.channel, videos: 0, comments: 0, replies: 0 });
      ch.videos++; ch.comments += p.c; ch.replies += p.r;
      var pm = v.pub.slice(0, 7);
      pubMonth[pm] = (pubMonth[pm] || 0) + 1;
      var bk = v.topic + '|' + (v.even ? 'even' : 'other');
      var b = breakdown[bk] || (breakdown[bk] = { topic: v.topic, even: v.even, videos: 0, comments: 0, replies: 0 });
      b.videos++; b.comments += p.c; b.replies += p.r;
      if (v.status === 'comments_disabled') disabled++;
      else perVideoTotals.push(total);
      if (total > 0) videosWithComments++;
    }

    // Months axis: the comment-date range actually present, or the filter range if wider data is absent.
    var allMonths = Object.keys(monthTop).concat(Object.keys(monthRep)).sort();
    var commentMonths = allMonths.length ? monthList(allMonths[0], allMonths[allMonths.length - 1]) : [];
    var pubKeys = Object.keys(pubMonth).sort();
    var pubMonths = pubKeys.length ? monthList(pubKeys[0], pubKeys[pubKeys.length - 1]) : [];

    var totals = videoRows.map(function (r) { return r.comments + r.replies; }).sort(function (a, b) { return b - a; });
    var allTotal = sum(totals);
    function share(k) { return allTotal ? sum(totals.slice(0, k)) / allTotal : null; }

    var authorValues = Array.from(authorCounts.values());
    return {
      summary: {
        videos: videoRows.length, videosWithComments: videosWithComments, videosCommentsDisabled: disabled,
        topLevel: topLevel, replies: replies, rows: topLevel + replies,
        replyShare: topLevel + replies ? replies / (topLevel + replies) : null,
        distinctAuthors: authorCounts.size, unknownAuthorRows: unknownAuthor,
        likesTotal: sum(likes), likesMean: mean(likes), likesMedian: median(likes),
        likesMax: likes.length ? likes.reduce(function (a, b) { return b > a ? b : a; }, 0) : null,
        lengthMean: mean(lens), lengthMedian: median(lens),
        firstDate: dMin, lastDate: dMax,
        top1Share: share(1), top3Share: share(3), top10Share: share(10)
      },
      months: {
        comments: commentMonths,
        topLevel: commentMonths.map(function (m) { return monthTop[m] || 0; }),
        replies: commentMonths.map(function (m) { return monthRep[m] || 0; }),
        published: pubMonths,
        publishedCounts: pubMonths.map(function (m) { return pubMonth[m] || 0; })
      },
      hist: {
        commentsPerVideo: histogram(perVideoTotals, COMMENTS_PER_VIDEO),
        likes: histogram(likes, LIKES),
        length: histogram(lens, LENGTH),
        authors: histogram(authorValues, AUTHOR_COUNTS)
      },
      videos: videoRows,
      channels: Object.keys(channelMap).map(function (k) { return channelMap[k]; }),
      breakdown: Object.keys(breakdown).sort().map(function (k) { return breakdown[k]; })
    };
  }

  var api = { compute: compute, median: median, mean: mean, monthList: monthList, histogram: histogram };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  root.ExplorerCore = api;
})(typeof window !== 'undefined' ? window : globalThis);
