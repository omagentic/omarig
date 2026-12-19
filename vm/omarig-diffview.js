// omarig's diff view (OMARIG-67): a seat's changes, per repo, against main or uncommitted only, as a
// file tree and diffs drawn by diff2html. The data comes inline as JSON (never as script) and, for
// the other mode or "Hide whitespace changes", from diff.json next to the page. Data reaches the page only through
// textContent; only diff2html's own output (which escapes the diff text) becomes HTML.
// The draw rules (what starts collapsed) are decided by the server and only followed here.
(function () {
  "use strict";
  var data = JSON.parse(document.getElementById("data").textContent);
  var state = { format: "side-by-side", repo: "all", search: "", mode: "against-main", ws: false };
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

  function matches(f) {
    return !state.search || f.path.toLowerCase().indexOf(state.search) !== -1;
  }

  function fileId(ri, fi) { return "file-" + ri + "-" + fi; }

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

  function renderTree(node, parent, ri, closed) {
    var ul = el("ul");
    Object.keys(node.dirs).sort().forEach(function (name) {
      var li = el("li", "dir" + (closed && !state.search ? " closed" : ""));
      var label = el("button", "dirname", name + "/");
      label.type = "button";
      label.addEventListener("click", function () { li.classList.toggle("closed"); });
      li.appendChild(label);
      renderTree(node.dirs[name], li, ri, closed);
      ul.appendChild(li);
    });
    node.files.forEach(function (e) {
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

  function show(ri, fi) {
    var box = document.getElementById(fileId(ri, fi));
    if (!box) return;
    if (box.dataset.drawn !== "1") draw(box, data.repos[ri].files[fi]);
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
    if (data.reposCutOff) {
      host.appendChild(el("p", "note-box", "At most " + data.reposMax + " repos can be shown at the moment; " +
        "the rest were cut off."));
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
        if (f.collapsed) placeholder(box, f); else draw(box, f);
        host.appendChild(box);
      });
    });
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
    sel.value = state.repo;
    sel.parentNode.hidden = data.repos.length < 2;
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
