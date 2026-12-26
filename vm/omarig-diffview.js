// omarig's diff view (OMARIG-67): a seat's changes, per repo, against main or uncommitted only, as a
// file tree and diffs drawn by diff2html. The data comes inline as JSON (never as script) and, for
// the other mode or "Hide whitespace changes", from diff.json next to the page. Data reaches the page only through
// textContent; only diff2html's own output (which escapes the diff text) becomes HTML.
// The draw rules (what starts collapsed) are decided by the server and only followed here.
// A .md file's reading view (OMARIG-99) comes from md.json when it is opened: a closed tree of node
// types, built here with createElement and textContent only. No element of a node type the tree
// doesn't have, no image, and a link only to http, https or mailto (the server's rule, checked again).
// Document folders (OMARIG-100) come in the data as data.docs: a group "Documents" after the repos;
// a file's content comes from doc.json when it is opened, as the reading view's tree, as text (shown
// through textContent in a <pre>) or as a note with the file's size.
(function () {
  "use strict";
  var data = JSON.parse(document.getElementById("data").textContent);
  var state = { format: "side-by-side", repo: "all", search: "", mode: "against-main", ws: false, read: {} };
  // Reading views and documents fetched since the last load of the data: key -> md.json's or
  // doc.json's answer (a document's key starts with "docs\n", a repo file's never does).
  var docs = {};
  var NAMES = { N: "new", M: "modified", D: "deleted", R: "renamed" };

  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined) e.textContent = text;
    return e;
  }

  function counts(add, del) {
    var s = el("span", "counts");
    s.appendChild(el("span", "add", "+" + add));
    s.appendChild(el("span", "del", "−" + del));
    return s;
  }

  function visibleRepos() {
    return data.repos.map(function (r, i) { return { repo: r, index: i }; })
      .filter(function (x) { return state.repo === "all" || String(x.index) === state.repo; });
  }

  // The document folders the picker shows: all of them with "all", one with "d<index>".
  function visibleDocs() {
    return (data.docs || []).map(function (d, i) { return { folder: d, index: i }; })
      .filter(function (x) { return state.repo === "all" || "d" + x.index === state.repo; });
  }

  // A file size as the page shows it.
  function sizeText(n) {
    n = Number(n) || 0;
    if (n < 1024) return n + " bytes";
    if (n < 1024 * 1024) return (n / 1024).toFixed(1) + " KiB";
    return (n / 1024 / 1024).toFixed(1) + " MiB";
  }

  function matches(f) {
    return !state.search || f.path.toLowerCase().indexOf(state.search) !== -1;
  }

  function fileId(ri, fi) { return "file-" + ri + "-" + fi; }

  function docId(di, fi) { return "doc-" + di + "-" + fi; }

  // A nested folder tree {dirs: {name: node}, files: [{name, file, index}]} of one repo.
  function buildTree(files) {
    var root = { dirs: {}, files: [] };
    files.forEach(function (f, i) {
      if (!matches(f)) return;
      var parts = f.path.split("/"), node = root;
      parts.slice(0, -1).forEach(function (p) {
        if (!Object.prototype.hasOwnProperty.call(node.dirs, p)) node.dirs[p] = { dirs: {}, files: [] };
        node = node.dirs[p];
      });
      node.files.push({ name: parts[parts.length - 1], file: f, index: i });
    });
    return root;
  }

  // A tree's folders and files; for a document folder (doc) a file has its size and no status.
  function renderTree(node, parent, ri, closed, doc) {
    var ul = el("ul");
    Object.keys(node.dirs).sort().forEach(function (name) {
      var li = el("li", "dir" + (closed && !state.search ? " closed" : ""));
      var label = el("button", "dirname", name + "/");
      label.type = "button";
      label.addEventListener("click", function () { li.classList.toggle("closed"); });
      li.appendChild(label);
      renderTree(node.dirs[name], li, ri, closed, doc);
      ul.appendChild(li);
    });
    node.files.forEach(function (e) {
      if (doc) return ul.appendChild(docLink(ri, e));
      var f = e.file, li = el("li", "file st-" + f.status);
      var a = el("a");
      a.href = "#" + fileId(ri, e.index);
      var badge = el("span", "badge st-" + f.status, f.status);
      badge.title = f.status === "R" ? "renamed from " + f.old : NAMES[f.status] || "";
      a.appendChild(badge);
      a.appendChild(el("span", "fname", e.name));
      if (f.status === "R") a.title = "renamed from " + f.old;
      if (f.untracked) a.appendChild(el("span", "tag", "untracked"));
      if (f.wsOnly) a.appendChild(el("span", "tag", "whitespace only"));
      a.appendChild(f.binary ? el("span", "counts", "binary") : counts(f.add, f.del));
      a.addEventListener("click", function (ev) {
        ev.preventDefault();
        show(ri, e.index);
      });
      li.appendChild(a);
      ul.appendChild(li);
    });
    parent.appendChild(ul);
  }

  // A document's entry in the side tree: its name and size, a link to its box.
  function docLink(di, e) {
    var li = el("li", "file doc"), a = el("a");
    a.href = "#" + docId(di, e.index);
    a.appendChild(el("span", "fname", e.name));
    a.appendChild(el("span", "counts", sizeText(e.file.size)));
    a.addEventListener("click", function (ev) {
      ev.preventDefault();
      var box = document.getElementById(docId(di, e.index));
      if (!box) return;
      box.scrollIntoView({ block: "start" });
      document.querySelectorAll("#tree a.active").forEach(function (x) { x.classList.remove("active"); });
      a.classList.add("active");
    });
    li.appendChild(a);
    return li;
  }

  function show(ri, fi) {
    var box = document.getElementById(fileId(ri, fi));
    if (!box) return;
    var body = box.querySelector(".filebody");
    if (body && body.dataset.drawn === "0") draw(body, data.repos[ri].files[fi]);
    box.scrollIntoView({ block: "start" });
    document.querySelectorAll("#tree a.active").forEach(function (a) { a.classList.remove("active"); });
    var link = document.querySelector('#tree a[href="#' + fileId(ri, fi) + '"]');
    if (link) link.classList.add("active");
  }

  function draw(box, f) {
    box.dataset.drawn = "1";
    box.textContent = "";
    if (f.binary) {
      box.appendChild(el("p", "note-box", f.path + ": binary file changed"));
      return;
    }
    if (f.tooLarge) {
      box.appendChild(el("p", "note-box", f.path + ": too large to show here"));
      return;
    }
    if (!f.diff) {
      box.appendChild(el("p", "note-box", f.path + ": whitespace only (hidden)"));
      return;
    }
    var target = el("div");
    box.appendChild(target);
    var ui = new Diff2HtmlUI(target, f.diff, {
      outputFormat: state.format,
      drawFileList: false,
      matching: "lines",
      highlight: true,
      fileContentToggle: false,
      synchronisedScroll: true,
      stickyFileHeaders: false
    });
    ui.draw();
    ui.highlightCode();
  }

  function placeholder(box, f) {
    box.dataset.drawn = "0";
    box.textContent = "";
    var p = el("div", "collapsed");
    p.appendChild(el("strong", null, f.path));
    p.appendChild(el("span", null, " — " + f.collapsed + ". "));
    var b = el("button", null, "Show diff");
    b.type = "button";
    b.addEventListener("click", function () { draw(box, f); });
    p.appendChild(b);
    box.appendChild(p);
  }

  function renderDiffs() {
    var host = document.getElementById("diffs");
    host.textContent = "";
    if (data.reposCutOff || data.docsCutOff) {
      host.appendChild(el("p", "note-box", "At most " + data.reposMax + " repos and document folders can be " +
        "shown at the moment; the rest were cut off" + (data.docsCutOff ? " (" + data.docsCutOff +
        " document folder" + (data.docsCutOff === 1 ? "" : "s") + " among them)." : ".")));
    }
    var shared = false;
    visibleRepos().forEach(function (x) {
      var r = x.repo;
      if (r.group === "shared" && !shared) { shared = true; host.appendChild(el("h2", "group-head", "Shared repos")); }
      host.appendChild(el("h2", "repo-head", repoLabel(r) + (r.head ? " @ " + r.head : "")));
      if (r.error) { host.appendChild(el("p", "note-box", r.path + ": " + r.error)); return; }
      if (r.fallback) host.appendChild(el("p", "note-box", fallbackNote(r)));
      if (!r.files.length) {
        host.appendChild(el("p", "note-box", r.mode === "against-main" ? "No changes against main." :
          "No uncommitted changes."));
      }
      if (r.untrackedLeftOut) {
        host.appendChild(el("p", "note-box", r.untrackedLeftOut + " more untracked files are not shown."));
      }
      r.files.forEach(function (f, fi) {
        if (!matches(f)) return;
        var box = el("div", "filebox");
        box.id = fileId(x.index, fi);
        paint(box, x.index, fi);
        host.appendChild(box);
      });
    });
    var folders = visibleDocs();
    if (folders.length) host.appendChild(el("h2", "group-head", "Documents"));
    folders.forEach(function (x) {
      var d = x.folder;
      host.appendChild(el("h2", "repo-head", d.path));
      if (d.error) { host.appendChild(el("p", "note-box", d.path + ": " + d.error)); return; }
      if (!d.files.length) host.appendChild(el("p", "note-box", "No documents in this folder."));
      if (d.filesLeftOut) host.appendChild(el("p", "note-box", d.filesLeftOut + " more files are not shown."));
      if (d.cutShort) {
        host.appendChild(el("p", "note-box", "This folder has more entries or deeper folders than the view " +
          "looks at; some files are not shown."));
      }
      d.files.forEach(function (f, fi) {
        if (!matches(f)) return;
        var box = el("div", "filebox");
        box.id = docId(x.index, fi);
        var body = el("div", "filebody");
        box.appendChild(body);
        docPlaceholder(body, x.index, f);
        host.appendChild(box);
      });
    });
  }

  // A document's box before it is opened: its name, its size and an Open button.
  function docPlaceholder(body, di, f) {
    body.dataset.drawn = "0";
    body.textContent = "";
    var p = el("div", "collapsed");
    p.appendChild(el("strong", null, f.path));
    p.appendChild(el("span", null, " — " + sizeText(f.size) + ". "));
    var b = el("button", null, "Open");
    b.type = "button";
    b.addEventListener("click", function () { openDoc(body, di, f); });
    p.appendChild(b);
    body.appendChild(p);
  }

  // A document from doc.json, kept like a reading view: a tree, a text or a final note; asked again
  // after busy and gone.
  function openDoc(body, di, f) {
    var key = "docs\n" + data.docs[di].path + "\n" + f.path;
    body.dataset.drawn = "d";
    body.textContent = "";
    if (Object.prototype.hasOwnProperty.call(docs, key)) return showDoc(body, f, docs[key]);
    body.appendChild(el("p", "note-box", f.path + ": loading"));
    var url = "doc.json?doc=" + di + "&path=" + encodeURIComponent(f.path);
    fetch(url, { credentials: "omit" }).then(function (res) {
      if (!res.ok) throw new Error(String(res.status));
      return res.json();
    }).then(function (doc) {
      if (doc && (Array.isArray(doc.tree) || typeof doc.text === "string" || doc.final === true)) docs[key] = doc;
      if (body.isConnected && body.dataset.drawn === "d") showDoc(body, f, doc);
    }).catch(function (e) {
      if (!body.isConnected || body.dataset.drawn !== "d") return;
      body.textContent = "";
      body.appendChild(el("p", "note-box", f.path + ": could not load the document (" + e.message +
        "); the seat may have ended. Reload the page."));
    });
  }

  // One file's box: for a .md file the Diff | Read switch, then the diff or its reading view.
  function paint(box, ri, fi) {
    var f = data.repos[ri].files[fi], key = readKey(ri, f);
    box.textContent = "";
    if (f.md) {
      var bar = el("div", "readbar");
      [["Diff", false], ["Read", true]].forEach(function (b) {
        var btn = el("button", state.read[key] === b[1] || (!b[1] && !state.read[key]) ? "on" : null, b[0]);
        btn.type = "button";
        btn.addEventListener("click", function () {
          if (b[1]) state.read[key] = true; else delete state.read[key];
          paint(box, ri, fi);
        });
        bar.appendChild(btn);
      });
      box.appendChild(bar);
    }
    var body = el("div", "filebody");
    box.appendChild(body);
    if (f.md && state.read[key]) drawRead(body, ri, f);
    else if (f.collapsed) placeholder(body, f);
    else draw(body, f);
  }

  // A file's key for its reading state: the repo's and the file's path, so it survives a re-render
  // and a switch of mode or whitespace (the data is new then, the reading view is fetched again).
  function readKey(ri, f) { return data.repos[ri].path + "\n" + f.path; }

  function drawRead(body, ri, f) {
    var key = readKey(ri, f);
    body.dataset.drawn = "r";
    body.textContent = "";
    if (Object.prototype.hasOwnProperty.call(docs, key)) return showDoc(body, f, docs[key]);
    body.appendChild(el("p", "note-box", f.path + ": loading the reading view"));
    var url = "md.json?repo=" + ri + "&path=" + encodeURIComponent(f.path);
    fetch(url, { credentials: "omit" }).then(function (res) {
      if (!res.ok) throw new Error(String(res.status));
      return res.json();
    }).then(function (doc) {
      if (doc && (Array.isArray(doc.tree) || doc.final === true)) docs[key] = doc;  // busy, gone: ask again
      if (body.isConnected && body.dataset.drawn === "r") showDoc(body, f, doc);
    }).catch(function (e) {
      if (!body.isConnected || body.dataset.drawn !== "r") return;
      body.textContent = "";
      body.appendChild(el("p", "note-box", f.path + ": could not load the reading view (" + e.message +
        "); the seat may have ended. Reload the page."));
    });
  }

  // A reading view's or document's answer: the tree, a text (documents only) or the note, with the
  // file's size when the answer has one.
  function showDoc(body, f, doc) {
    body.textContent = "";
    if (doc && typeof doc.text === "string") {
      body.appendChild(el("pre", "doc-text", doc.text));
      return;
    }
    if (!doc || !Array.isArray(doc.tree)) {
      var size = doc && typeof doc.size === "number" ? " (" + sizeText(doc.size) + ")" : "";
      body.appendChild(el("p", "note-box", f.path + ": " + String((doc && doc.note) || "no reading view") + size));
      return;
    }
    var page = el("div", "md");
    mdBlocks(page, doc.tree, 0);
    body.appendChild(page);
  }

  // The tree's blocks as elements; a node type not named here is left out.
  function mdBlocks(parent, nodes, depth) {
    if (!Array.isArray(nodes) || depth > 120) return;
    nodes.forEach(function (n) {
      var e = mdBlock(n || {}, depth);
      if (e) parent.appendChild(e);
    });
  }

  function mdBlock(n, depth) {
    var e;
    switch (n.t) {
      case "h":
        e = el("h" + Math.min(6, Math.max(1, Number(n.n) | 0)));
        mdInlines(e, n.c, depth);
        return e;
      case "p":
        e = el("p");
        mdInlines(e, n.c, depth);
        return e;
      case "code":
        e = el("pre");
        if (n.lang) e.appendChild(el("span", "lang", String(n.lang)));
        e.appendChild(el("code", null, String(n.x || "")));
        return e;
      case "quote":
        e = el("blockquote");
        mdBlocks(e, n.c, depth + 1);
        return e;
      case "ul":
      case "ol":
        e = el(n.t);
        if (n.t === "ol" && Number(n.start) > 1) e.start = Number(n.start) | 0;
        (Array.isArray(n.items) ? n.items : []).forEach(function (item) {
          var li = el("li");
          mdBlocks(li, item, depth + 1);
          e.appendChild(li);
        });
        return e;
      case "table":
        return mdTable(n, depth);
      case "hr":
        return el("hr");
      default:
        return null;
    }
  }

  function mdTable(n, depth) {
    var table = el("table"), align = Array.isArray(n.align) ? n.align : [];
    function row(parent, cells, tag) {
      var tr = el("tr");
      (Array.isArray(cells) ? cells : []).forEach(function (c, i) {
        var a = align[i], cell = el(tag, a === "left" || a === "right" || a === "center" ? "al-" + a : null);
        mdInlines(cell, c, depth);
        tr.appendChild(cell);
      });
      parent.appendChild(tr);
    }
    var head = el("thead"), rows = el("tbody");
    row(head, n.head, "th");
    (Array.isArray(n.rows) ? n.rows : []).forEach(function (r) { row(rows, r, "td"); });
    table.appendChild(head);
    table.appendChild(rows);
    var wrap = el("div", "md-table");
    wrap.appendChild(table);
    return wrap;
  }

  // Inline nodes; an image is only its text, a link only with a target mdHref allows.
  function mdInlines(parent, nodes, depth) {
    if (!Array.isArray(nodes) || depth > 120) return;
    nodes.forEach(function (n) {
      n = n || {};
      var e;
      switch (n.t) {
        case "text":
          parent.appendChild(document.createTextNode(String(n.x || "")));
          return;
        case "em":
        case "strong":
        case "del":
          e = el(n.t);
          mdInlines(e, n.c, depth + 1);
          parent.appendChild(e);
          return;
        case "code":
          parent.appendChild(el("code", null, String(n.x || "")));
          return;
        case "a":
          if (!mdHref(n.href)) { mdInlines(parent, n.c, depth + 1); return; }
          e = el("a");
          e.href = n.href;
          e.target = "_blank";
          e.rel = "noopener noreferrer";
          mdInlines(e, n.c, depth + 1);
          parent.appendChild(e);
          return;
        case "img":
          parent.appendChild(el("span", "img-alt", "[image: " + String(n.alt || "") + "]"));
          return;
        case "br":
          parent.appendChild(el("br"));
          return;
        default:
          return;
      }
    });
  }

  // The server's link rule (diff_md_href), again: http, https or mailto, no space, control
  // character, <, >, " or backslash.
  function mdHref(href) {
    return typeof href === "string" && href.length <= 4096 &&
      /^(https?:\/\/|mailto:)[^\s<>"\\\u0000-\u001f\u007f-\u009f\u2028\u2029]*$/i.test(href);
  }

  function renderSide() {
    var tree = document.getElementById("tree");
    tree.textContent = "";
    var shared = false;
    visibleRepos().forEach(function (x) {
      var r = x.repo, files = r.files || [];
      var sum = files.reduce(function (s, f) { s.a += f.add; s.d += f.del; return s; }, { a: 0, d: 0 });
      if (r.group === "shared" && !shared) { shared = true; tree.appendChild(el("div", "group-head", "Shared repos")); }
      var node = el("div", "repo");
      var head = el("div", "repo-name", repoLabel(r) + " ");
      head.title = r.path;
      head.appendChild(counts(sum.a, sum.d));
      node.appendChild(head);
      if (r.fallback) node.appendChild(el("div", "note-box", fallbackNote(r)));
      if (r.error) node.appendChild(el("div", "note-box", r.error));
      else renderTree(buildTree(files), node, x.index, r.foldersCollapsed);
      tree.appendChild(node);
    });
    var folders = visibleDocs();
    if (folders.length) tree.appendChild(el("div", "group-head", "Documents"));
    folders.forEach(function (x) {
      var d = x.folder, node = el("div", "repo");
      var head = el("div", "repo-name", d.path);
      head.title = d.path;
      node.appendChild(head);
      if (d.error) node.appendChild(el("div", "note-box", d.error));
      else renderTree(buildTree(d.files), node, x.index, false, true);
      tree.appendChild(node);
    });
  }

  // A repo's name on the page: a worktree says so, and the branch follows when git names one.
  function repoLabel(r) {
    return r.name + (r.worktree ? " (worktree)" : "") + (r.branch ? " \u00b7 " + r.branch : "");
  }

  // A repo where "against main" can't be built shows its uncommitted changes, and says why.
  function fallbackNote(r) {
    return "Against main unavailable (" + (r.fallbackReason || "unknown") + "); showing uncommitted changes";
  }

  function renderAll() {
    renderSide();
    renderDiffs();
  }

  function fillPicker() {
    var sel = document.getElementById("repo");
    sel.textContent = "";
    var all = el("option", null, "All repos (" + data.repos.length + ")");
    all.value = "all";
    sel.appendChild(all);
    var group = null;
    data.repos.forEach(function (r, i) {
      if (r.group === "shared" && !group) {
        group = el("optgroup");
        group.label = "Shared repos";
        sel.appendChild(group);
      }
      var o = el("option", null, repoLabel(r) + (r.fallback ? " (uncommitted only)" : ""));
      o.value = String(i);
      o.title = r.path;
      (group || sel).appendChild(o);
    });
    var folders = data.docs || [];
    if (folders.length) {
      var dg = el("optgroup");
      dg.label = "Documents";
      folders.forEach(function (d, i) {
        var o = el("option", null, d.path);
        o.value = "d" + i;
        dg.appendChild(o);
      });
      sel.appendChild(dg);
    }
    if (!Array.prototype.some.call(sel.options, function (o) { return o.value === state.repo; })) {
      state.repo = "all";
    }
    sel.value = state.repo;
    sel.parentNode.hidden = data.repos.length + folders.length < 2;
  }

  function setFormat(fmt) {
    state.format = fmt;
    document.getElementById("sbs").classList.toggle("on", fmt === "side-by-side");
    document.getElementById("lbl").classList.toggle("on", fmt === "line-by-line");
    renderDiffs();
  }

  // The other mode and the -w diff are built by the server only when a switch asks for them.
  function reload() {
    var q = ["mode=" + (state.mode === "uncommitted" ? "uncommitted" : "against-main")];
    if (state.ws) q.push("whitespace=1");
    var url = "diff.json?" + q.join("&");
    document.body.classList.add("loading");
    fetch(url, { credentials: "omit" }).then(function (res) {
      if (!res.ok) throw new Error(String(res.status));
      return res.json();
    }).then(function (d) {
      data = d;
      docs = {};
      fillPicker();
      renderAll();
    }).catch(function (e) {
      document.getElementById("diffs").prepend(el("p", "note-box", "Could not load the changes (" + e.message +
        "); the seat may have ended. Reload the page."));
    }).then(function () { document.body.classList.remove("loading"); });
  }

  document.getElementById("sbs").addEventListener("click", function () { setFormat("side-by-side"); });
  document.getElementById("lbl").addEventListener("click", function () { setFormat("line-by-line"); });
  document.getElementById("ws").addEventListener("change", function (ev) {
    state.ws = ev.target.checked;
    reload();
  });
  document.getElementById("mode").addEventListener("change", function (ev) {
    state.mode = ev.target.value;
    reload();
  });
  document.getElementById("repo").addEventListener("change", function (ev) {
    state.repo = ev.target.value;
    renderAll();
  });
  document.getElementById("search").addEventListener("input", function (ev) {
    state.search = ev.target.value.trim().toLowerCase();
    renderAll();
  });
  // The page's data is always against main, whole and unfiltered: a reload must not keep a control
  // the browser restored (Firefox on reload, Chrome on back/forward) that says otherwise.
  document.getElementById("mode").value = state.mode;
  document.getElementById("ws").checked = state.ws;
  document.getElementById("search").value = "";
  fillPicker();
  renderAll();
})();
