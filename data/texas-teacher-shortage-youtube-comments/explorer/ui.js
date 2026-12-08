/* Explorer UI: reads filters, calls ExplorerCore.compute, draws numbers, SVG charts and tables. */
(function () {
  'use strict';
  var data = window.EXPLORER_DATA;
  var core = window.ExplorerCore;
  var $ = function (id) { return document.getElementById(id); };
  var fmt = function (n) { return n === null || n === undefined ? '-' : Number(n).toLocaleString('en-US'); };
  var fmt1 = function (n) { return n === null || n === undefined ? '-' : Number(n).toLocaleString('en-US', { maximumFractionDigits: 1 }); };
  var pct = function (x) { return x === null || x === undefined ? '-' : (x * 100).toFixed(1) + '%'; };
  function esc(s) {
    return String(s === null || s === undefined ? '' : s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }

  var TOPIC_LABEL = { shortage_staffing: 'Shortage / staffing / quitting', pay_certification_other: 'Pay, certification & other' };
  var topicLabel = function (t) { return TOPIC_LABEL[t] || t; };

  var HELP = {
    videos: 'Videos included under the current filters.',
    comments: 'Top-level comments: the ones that start a thread. Replies are counted separately.',
    replies: 'Replies to comments.',
    commenters: 'Different YouTube channel IDs among the rows shown. Names are not in this page.',
    likes: 'Likes on each comment, as of the collection date.',
    length: 'Length of the comment text in characters.',
    dates: 'Dates when the comments were written (not when the videos were posted).',
    concentration: 'Share of all rows (comments and replies) in the videos with the most comments, under the current filters.',
    views: 'Video views on the collection date.',
    reported: 'Comment count YouTube showed for the video on the collection date (comments plus replies).',
    topic: 'Our keyword-based group for the video. See "What these terms mean".',
    even: 'Whether the video is in the even sample: found by the same search for every month. See "What these terms mean".',
    status: '"ok" means comments were collected. "comments_disabled" means the video owner turned comments off.'
  };

  var state = { sortKey: 'comments', sortDir: -1, limit: 25, text: '', result: null };

  function readFilters() {
    var topics = [];
    Object.keys(TOPIC_LABEL).forEach(function (t) { if ($('topic-' + t).checked) topics.push(t); });
    var cFrom = $('c-from').value, cTo = $('c-to').value, pFrom = $('p-from').value, pTo = $('p-to').value;
    return {
      topics: topics,
      evenOnly: $('even-only').checked,
      includeReplies: $('include-replies').checked,
      cFrom: cFrom ? cFrom + '-01' : '0000-01-01',
      cTo: cTo ? cTo + '-31' : '9999-12-31',
      pFrom: pFrom ? pFrom + '-01' : '0000-01-01',
      pTo: pTo ? pTo + '-31' : '9999-12-31'
    };
  }

  /* ---------- charts ---------- */
  function niceTop(v) {
    // Axis top that is 4 equal whole-number steps (0, s, 2s, 3s, 4s).
    var raw = Math.max(v, 4) / 4;
    var p = Math.pow(10, Math.floor(Math.log10(raw)));
    var scale = [1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10], step = 10 * p;
    for (var i = 0; i < scale.length; i++) { if (scale[i] * p >= raw) { step = scale[i] * p; break; } }
    return Math.max(1, Math.ceil(step)) * 4;
  }
  function barChart(el, labels, series, opts) {
    opts = opts || {};
    if (!labels.length) { el.innerHTML = '<p class="muted">No data for the current filters.</p>'; return; }
    var W = opts.width || 720, H = opts.height || 210, m = { l: 48, r: 8, t: 8, b: opts.rotate ? 54 : 30 };
    var pw = W - m.l - m.r, ph = H - m.t - m.b;
    var totals = labels.map(function (_, i) { return series.reduce(function (s, x) { return s + x.values[i]; }, 0); });
    var top = niceTop(Math.max.apply(null, totals.concat([1])));
    var bw = pw / labels.length, svg = [];
    for (var t = 0; t <= 4; t++) {
      var val = top * t / 4, y = m.t + ph - (ph * t / 4);
      svg.push('<line x1="' + m.l + '" x2="' + (W - m.r) + '" y1="' + y + '" y2="' + y + '" class="grid"/>');
      svg.push('<text x="' + (m.l - 6) + '" y="' + (y + 4) + '" class="axis" text-anchor="end">' + fmt(Math.round(val)) + '</text>');
    }
    var every = labels.length > 14 ? Math.ceil(labels.length / (opts.rotate ? 14 : 10)) : 1;
    labels.forEach(function (label, i) {
      var x = m.l + i * bw, yBase = m.t + ph;
      series.forEach(function (s) {
        var h = ph * s.values[i] / top;
        yBase -= h;
        if (s.values[i] > 0) {
          svg.push('<rect x="' + (x + bw * 0.1) + '" y="' + yBase + '" width="' + Math.max(1, bw * 0.8) + '" height="' + h +
            '" fill="' + s.color + '"><title>' + esc(label) + ' - ' + esc(s.name) + ': ' + fmt(s.values[i]) + '</title></rect>');
        }
      });
      if (i % every === 0) {
        var cx = x + bw / 2, cy = m.t + ph + 14;
        if (opts.rotate) svg.push('<text x="' + cx + '" y="' + cy + '" class="axis" text-anchor="end" transform="rotate(-40 ' + cx + ' ' + cy + ')">' + esc(label) + '</text>');
        else svg.push('<text x="' + cx + '" y="' + cy + '" class="axis" text-anchor="middle">' + esc(label) + '</text>');
      }
    });
    var legend = series.length > 1 ? '<div class="legend">' + series.map(function (s) {
      return '<span><i style="background:' + s.color + '"></i>' + esc(s.name) + '</span>'; }).join('') + '</div>' : '';
    el.innerHTML = legend + '<svg viewBox="0 0 ' + W + ' ' + H + '" role="img">' + svg.join('') + '</svg>';
  }

  /* ---------- tables ---------- */
  function table(el, columns, rows) {
    var head = '<tr>' + columns.map(function (c) {
      var cls = (c.num ? 'num ' : '') + (c.key ? 'sortable' : '');
      return '<th' + (cls ? ' class="' + cls.trim() + '"' : '') + (c.key ? ' data-key="' + c.key + '"' : '') +
        (c.help ? ' title="' + esc(c.help) + '"' : '') + '>' + esc(c.label) +
        (c.key && c.key === state.sortKey ? (state.sortDir < 0 ? ' \u25BC' : ' \u25B2') : '') + '</th>'; }).join('') + '</tr>';
    var body = rows.map(function (r) {
      return '<tr>' + columns.map(function (c) {
        var v = c.render ? c.render(r) : esc(r[c.field]);
        return '<td' + (c.num ? ' class="num"' : '') + '>' + v + '</td>'; }).join('') + '</tr>'; }).join('');
    el.innerHTML = '<table><thead>' + head + '</thead><tbody>' + body + '</tbody></table>';
  }

  var VIDEO_COLUMNS = [
    { label: 'Title', key: 'title', render: function (r) { return '<a href="https://www.youtube.com/watch?v=' + esc(r.id) + '" target="_blank" rel="noopener">' + esc(r.title) + '</a>'; } },
    { label: 'Channel', key: 'channel', field: 'channel' },
    { label: 'Published', key: 'pub', field: 'pub', help: 'Date the video was posted.' },
    { label: 'Topic group', key: 'topic', help: HELP.topic, render: function (r) { return esc(topicLabel(r.topic)); } },
    { label: 'In even sample', key: 'even', help: HELP.even, render: function (r) { return r.even ? 'yes' : 'no'; } },
    { label: 'Views', key: 'views', num: true, help: HELP.views, render: function (r) { return fmt(r.views); } },
    { label: 'YouTube-reported comments', key: 'reported', num: true, help: HELP.reported, render: function (r) { return fmt(r.reported); } },
    { label: 'Comments', key: 'comments', num: true, help: HELP.comments + ' Within the current filters.', render: function (r) { return fmt(r.comments); } },
    { label: 'Replies', key: 'replies', num: true, help: HELP.replies + ' Within the current filters.', render: function (r) { return fmt(r.replies); } },
    { label: 'Likes', key: 'likes', num: true, help: 'Total likes on this video\'s comments and replies within the current filters.', render: function (r) { return fmt(r.likes); } },
    { label: 'Status', key: 'status', field: 'status', help: HELP.status }
  ];

  function sortedVideos(result) {
    var rows = result.videos.slice();
    var q = state.text.trim().toLowerCase();
    if (q) rows = rows.filter(function (r) { return (r.title + ' ' + r.channel + ' ' + r.id).toLowerCase().indexOf(q) >= 0; });
    var k = state.sortKey, dir = state.sortDir;
    rows.sort(function (a, b) {
      var x = a[k], y = b[k];
      if (x === null || x === undefined) x = typeof y === 'number' ? -1 : '';
      if (y === null || y === undefined) y = typeof x === 'number' ? -1 : '';
      if (typeof x === 'boolean') { x = +x; y = +y; }
      if (x < y) return -dir;
      if (x > y) return dir;
      return a.id < b.id ? -1 : 1;
    });
    return rows;
  }

  function csvCell(v) {
    var s = v === null || v === undefined ? '' : String(v);
    return /[",\n]/.test(s) ? '"' + s.replace(/"/g, '""') + '"' : s;
  }
  function downloadVideoCsv() {
    var rows = sortedVideos(state.result);
    var cols = [['id', 'video_id'], ['title', 'title'], ['channel', 'channel'], ['pub', 'published'], ['topic', 'topic_group'],
      ['even', 'in_even_sample'], ['views', 'views'], ['reported', 'youtube_reported_comments'],
      ['comments', 'comments_in_filters'], ['replies', 'replies_in_filters'], ['likes', 'likes_in_filters'], ['status', 'status']];
    var text = cols.map(function (c) { return c[1]; }).join(',') + '\n' +
      rows.map(function (r) { return cols.map(function (c) { return csvCell(r[c[0]]); }).join(','); }).join('\n') + '\n';
    var a = document.createElement('a');
    a.href = URL.createObjectURL(new Blob([text], { type: 'text/csv' }));
    a.download = 'explorer_videos.csv';
    document.body.appendChild(a); a.click(); a.remove();
  }

  /* ---------- render ---------- */
  function card(label, value, note, help) {
    return '<div class="card"><div class="v">' + value + '</div><div class="l" title="' + esc(help || '') + '">' + esc(label) + '</div>' +
      (note ? '<div class="n">' + esc(note) + '</div>' : '') + '</div>';
  }

  function render() {
    var f = readFilters();
    var r = core.compute(data, f);
    state.result = r;
    var s = r.summary;

    $('cards').innerHTML =
      card('Videos', fmt(s.videos), fmt(s.videosWithComments) + ' with comments in range; ' + fmt(s.videosCommentsDisabled) + ' comments disabled', HELP.videos) +
      card('Comments (top-level)', fmt(s.topLevel), '', HELP.comments) +
      card('Replies', fmt(s.replies), pct(s.replyShare) + ' of comments + replies', HELP.replies) +
      card('Distinct commenters', fmt(s.distinctAuthors), fmt(s.unknownAuthorRows) + ' rows with no author ID', HELP.commenters) +
      card('Total likes', fmt(s.likesTotal), 'mean ' + fmt1(s.likesMean) + ', median ' + fmt1(s.likesMedian) + ', max ' + fmt(s.likesMax), HELP.likes) +
      card('Comment length (characters)', 'median ' + fmt1(s.lengthMedian), 'mean ' + fmt1(s.lengthMean), HELP.length) +
      card('Comment dates', esc(s.firstDate || '-'), 'to ' + esc(s.lastDate || '-'), HELP.dates) +
      card('Concentration', pct(s.top3Share), 'of comments + replies are in the 3 videos with the most; top 1: ' + pct(s.top1Share) + ', top 10: ' + pct(s.top10Share), HELP.concentration);

    barChart($('chart-months'), r.months.comments, [
      { name: 'Comments (top-level)', color: '#2b6cb0', values: r.months.topLevel },
      { name: 'Replies', color: '#90cdf4', values: r.months.replies }], { rotate: true, height: 240 });
    barChart($('chart-published'), r.months.published, [
      { name: 'Videos published', color: '#2f855a', values: r.months.publishedCounts }], { rotate: true, height: 240 });
    var small = { width: 380, height: 220 };
    barChart($('chart-cpv'), r.hist.commentsPerVideo.labels, [{ name: 'Videos', color: '#2b6cb0', values: r.hist.commentsPerVideo.counts }], small);
    barChart($('chart-likes'), r.hist.likes.labels, [{ name: 'Comments', color: '#2b6cb0', values: r.hist.likes.counts }], small);
    barChart($('chart-length'), r.hist.length.labels, [{ name: 'Comments', color: '#2b6cb0', values: r.hist.length.counts }], small);
    barChart($('chart-authors'), r.hist.authors.labels, [{ name: 'Commenters', color: '#2b6cb0', values: r.hist.authors.counts }], small);

    table($('table-breakdown'), [
      { label: 'Topic group', render: function (x) { return esc(topicLabel(x.topic)); } },
      { label: 'Sample', help: HELP.even, render: function (x) { return x.even ? 'even sample' : 'earlier manual searches'; } },
      { label: 'Videos', num: true, render: function (x) { return fmt(x.videos); } },
      { label: 'Comments', num: true, help: HELP.comments, render: function (x) { return fmt(x.comments); } },
      { label: 'Replies', num: true, render: function (x) { return fmt(x.replies); } }], r.breakdown);

    var channels = r.channels.slice().sort(function (a, b) { return (b.comments + b.replies) - (a.comments + a.replies) || b.videos - a.videos; }).slice(0, 15);
    table($('table-channels'), [
      { label: 'Channel', field: 'channel' },
      { label: 'Videos', num: true, render: function (x) { return fmt(x.videos); } },
      { label: 'Comments', num: true, help: HELP.comments, render: function (x) { return fmt(x.comments); } },
      { label: 'Replies', num: true, render: function (x) { return fmt(x.replies); } }], channels);

    renderVideoTable();
  }

  function renderVideoTable() {
    var rows = sortedVideos(state.result);
    var shown = state.limit === 0 ? rows : rows.slice(0, state.limit);
    $('video-count').textContent = 'Showing ' + fmt(shown.length) + ' of ' + fmt(rows.length) + ' videos';
    table($('table-videos'), VIDEO_COLUMNS, shown);
  }

  /* ---------- wiring ---------- */
  function setWindow(from, to) { $('c-from').value = from; $('c-to').value = to; render(); }

  function fillStaticText() {
    var n = { shortage_staffing: 0, pay_certification_other: 0, even: 0 };
    data.videos.forEach(function (v) { n[v.topic]++; if (v.even) n.even++; });
    $('lbl-shortage').textContent = topicLabel('shortage_staffing') + ' (' + fmt(n.shortage_staffing) + ' videos)';
    $('lbl-pay').textContent = topicLabel('pay_certification_other') + ' (' + fmt(n.pay_certification_other) + ' videos)';
    $('lbl-even').textContent = 'even sample only (' + fmt(n.even) + ' videos)';
    $('g-n-shortage').textContent = fmt(n.shortage_staffing);
    $('g-n-pay').textContent = fmt(n.pay_certification_other);
    $('g-n-even').textContent = fmt(n.even);
    $('g-n-other').textContent = fmt(data.videos.length - n.even);
  }

  function init() {
    $('meta').textContent = fmt(data.meta.videos) + ' videos, ' + fmt(data.meta.rows) + ' comments and replies (source: ' + data.meta.source + ').';
    fillStaticText();
    ['topic-shortage_staffing', 'topic-pay_certification_other', 'even-only', 'include-replies', 'c-from', 'c-to', 'p-from', 'p-to'].forEach(function (id) {
      $(id).addEventListener('change', render);
    });
    $('btn-window').addEventListener('click', function () { setWindow('2019-08', '2024-05'); });
    $('btn-all').addEventListener('click', function () { setWindow('', ''); });
    $('btn-reset').addEventListener('click', function () {
      Object.keys(TOPIC_LABEL).forEach(function (t) { $('topic-' + t).checked = true; });
      $('even-only').checked = false; $('include-replies').checked = true;
      $('c-from').value = ''; $('c-to').value = ''; $('p-from').value = ''; $('p-to').value = '';
      state.text = ''; $('video-filter').value = '';
      render();
    });
    $('video-limit').addEventListener('change', function () { state.limit = +this.value; renderVideoTable(); });
    $('video-filter').addEventListener('input', function () { state.text = this.value; renderVideoTable(); });
    $('btn-csv').addEventListener('click', downloadVideoCsv);
    $('table-videos').addEventListener('click', function (e) {
      var th = e.target.closest('th');
      if (!th || !th.getAttribute('data-key')) return;
      var key = th.getAttribute('data-key');
      if (state.sortKey === key) state.sortDir *= -1; else { state.sortKey = key; state.sortDir = -1; }
      renderVideoTable();
    });
    render();
  }
  init();
})();
