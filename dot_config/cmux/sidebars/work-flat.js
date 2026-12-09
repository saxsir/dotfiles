// work-flat: workspace を cmux 本体と同じ index 順の 1 本のリストで出す。
// 並べ替え・抜き出しをしないので、nextSidebarTab の移動順と画面の順が一致する。
// 見出しは cmux の workspace group の name と所属件数。index 順で group が変わる
// 位置に出す。group に属さない workspace が group の後に続くときだけ薄い
// "ungrouped" 見出しを出し、先頭の連続には出さない。
// 行は タイトル → 進捗ラベル → worktree 名 → Issue / PR の順で、中身の無い行は出さない。
// repo 名はグループと違うときだけ出し、経過時間は出さない。
// 入力待ち (needs_input / needs-attention) の行はオレンジのドットと強調背景、
// 動いている agent がいない行は薄く出す。最上部の "Work" の横に入力待ちの件数を出す。
// work-board を元にしている。
//   cmux sidebar select work-flat

const ORANGE = "#FF9F0A";

// Why-not: agents[0].status で working / idle を塗り分けない。cmux 0.65.2 では
// sidebar-state や hook セッション記録が idle でも agents[].status が working の
// まま残ることがあり、色が実態とずれる。ドットは NEEDS YOU と同じ判定だけ出す。
const DOT_HIDDEN = "#00000000";

const PR_COLOR = { open: "#34C759", merged: "#BF5AF2", closed: "#FF453A" };

const isPath = (t) => /^(…\/|\/|~\/)/.test(t ?? "");

const repoName = (root) => root.split("/").filter((p) => p).pop() ?? "";

// Claude が作業しているディレクトリ。w.directory は shell の cwd で、Claude が中で
// worktree に移っても repo root のままなので、worktree にいる agent を先に見る。
const WT = "/.claude/worktrees/";
const workDir = (w) =>
  (w.agents ?? []).map((a) => a.directory).find((d) => d?.includes(WT)) ??
  w.directory ??
  "";
const workRepo = (w) => repoName(workDir(w).split(WT)[0]);

// repo 名はグループ見出しでわかるので、行には出さない。グループに入っていない
// 行と、所属グループの repo と違う repo にいる行 (anchor は別 repo へ cd しても
// グループを動かさない) だけ出す。グループ名は "<owner頭文字>/<repo>"。
function repoIfNeeded(w) {
  const repo = workRepo(w);
  const g = (data.groups() ?? []).find((x) => x.id === w.group);
  return g && g.name.split("/").pop() === repo ? "" : repo;
}

// 同じタスクを回す workspace は同じ worktree に入るので、worktree 名を専用の行に
// 出して見分ける。PR 番号と同じ行だと幅が足りず末尾が切れるため。
// ブランチの feat/ 等にあたる "feat+" は落として名前に幅を回す。
const worktreeName = (w) =>
  workDir(w).split(WT)[1]?.split("/")[0]?.replace(/^[a-z]+\+/, "") ?? "";

function worktreeLabel(w) {
  const wt = worktreeName(w);
  if (!wt) return "";
  const repo = repoIfNeeded(w);
  return repo ? repo + "/" + wt : wt;
}

// dude は Issue のある作業のブランチを <issue番号>-<slug> で切るので、
// worktree 名の先頭の番号を Issue 番号とみなす。日付で始まる名前を拾わないよう
// 桁数は 5 までにし、番号の直後が数字 (2026-12-09-… のような日付) なら除く。
const issueNumber = (w) => worktreeName(w).match(/^(\d{1,5})-(?!\d)/)?.[1] ?? "";

// w.pr は cmux が shell のブランチから引くので、Claude が shell と別の worktree に
// いるときは別タスクの PR になりうる。そのときは出さない。
// 同じ worktree 内のサブディレクトリ違いでは消さないよう、worktree の単位で比べる。
const wtKey = (d) => {
  const [root, rest] = (d ?? "").split(WT);
  return rest === undefined ? root.replace(/\/+$/, "") : root + WT + rest.split("/")[0];
};
const prOf = (w) => (wtKey(workDir(w)) === wtKey(w.directory) ? w.pr : null);

// worktree 名の行の下に出す、Issue / PR (と必要なら repo 名) の行。
// worktree 名の行を出すときは repo 名を重ねない。
function metaLine(w) {
  const parts = [];
  const repo = repoIfNeeded(w);
  const issue = issueNumber(w);
  const pr = prOf(w);
  if (!worktreeName(w) && repo) parts.push(repo);
  if (issue) parts.push("#" + issue);
  if (pr) parts.push("PR #" + pr.number);
  return parts.join(" · ");
}

// Claude セッションを閉じると title がパス表記に戻るので、ブラウザ等のタブ名、
// それも無ければリポジトリ名で代える。
function headline(w) {
  const d = (w.description ?? "").split("\n")[0].trim();
  if (d) return d;
  if (w.agents?.[0]?.title) return w.agents[0].title;
  if (!isPath(w.title)) return w.title;
  const tab = (w.tabs ?? []).find((t) => t.title && !isPath(t.title));
  return tab?.title || workRepo(w) || w.title;
}


const needsYou = (w) =>
  w.status === "needs-attention" ||
  (w.agents ?? []).some((a) => a.status === "needs_input");

const parked = (w) =>
  !needsYou(w) && !(w.agents ?? []).some((a) => a.status !== "ended");

const entries = computed(() => {
  const all = (data.workspaces() ?? []).slice().sort((a, b) => a.index - b.index);
  const groups = new Map((data.groups() ?? []).map((g) => [g.id, g]));
  const gid = (w) => (w.group && groups.has(w.group) ? w.group : null);
  const out = [];
  let prev;
  let hdr = null;
  all.forEach((w, i) => {
    const g = gid(w);
    if (i === 0 || g !== prev) {
      if (g) {
        hdr = { id: "h:" + i, kind: "header", label: groups.get(g).name, count: 0, total: all.filter((x) => gid(x) === g).length };
        out.push(hdr);
      } else if (i > 0) {
        hdr = { id: "h:" + i, kind: "header", label: "ungrouped", count: 0, total: null };
        out.push(hdr);
      } else {
        hdr = null;
      }
    }
    if (hdr && hdr.total === null) hdr.count++;
    out.push({ id: "w:" + w.id, kind: "ws", ws: w });
    prev = g;
  });
  return out;
});

const needsCount = computed(() => (data.workspaces() ?? []).filter(needsYou).length);


function row(w) {
  return HStack({ spacing: 8 }, [
    Circle({ size: 7 }).fill(() => (needsYou(w()) ? ORANGE : DOT_HIDDEN)),
    VStack({ spacing: 1 }, [
      Text(() => headline(w()))
        .font(12).weight(() => (needsYou(w()) ? "semibold" : "regular"))
        .lineLimit(2).truncation("tail"),
      // 空の Text も 1 行分の高さを取るので、ラベルがあるときだけ置く
      ForEach(
        { items: () => (w().progress?.label ? [w().id] : []), key: (x) => x },
        () => Text(() => w().progress?.label ?? "")
          .font(10).color("tertiary").lineLimit(1).truncation("tail")
      ),
      ForEach(
        { items: () => (worktreeLabel(w()) ? [w().id] : []), key: (x) => x },
        () => Text(() => worktreeLabel(w()))
          .font(10).color("secondary").lineLimit(1).truncation("middle")
      ),
      ForEach(
        { items: () => (metaLine(w()) ? [w().id] : []), key: (x) => x },
        () => HStack({ spacing: 0 }, [
          Text(() => metaLine(w()))
            .font(10).color("tertiary").lineLimit(1).truncation("tail"),
          Text(() => (prOf(w())?.status ? " " + prOf(w()).status : ""))
            .font(10).color(() => PR_COLOR[prOf(w())?.status] ?? "tertiary")
            .lineLimit(1).fixedSize(),
        ])
      ),
    ])
      // Spacer を挟むと幅を分け合って文字の列が半分ほどに縮むので、
      // Spacer は置かずにこの列で残りの幅を取り、未読バッジを右端へ寄せる
      .frame({ maxWidth: "infinity", alignment: "leading" }),
    Text(() => (w().unread > 0 ? String(w().unread) : ""))
      .font(10).weight("semibold").color("#FFFFFF")
      .paddingHorizontal(() => (w().unread > 0 ? 5 : 0))
      .background(() => (w().unread > 0 ? "#FF453A" : null))
      .cornerRadius(8)
      .fixedSize(),
  ])
    .paddingHorizontal(10).paddingVertical(6)
    .cornerRadius(8)
    .background(() => (w().selected ? "#7f7f7f40" : needsYou(w()) ? "#FF9F0A1a" : null))
    .hoverBackground(() => (needsYou(w()) ? "#FF9F0A2e" : "#7f7f7f24"))
    .frame({ maxWidth: "infinity" })
    .opacity(() => (parked(w()) ? 0.6 : 1))
    .onTap(() => cmux("workspace.select", { workspace_id: w().id }));
}

function header(label, count, color) {
  return HStack({ spacing: 6 }, [
    Text(label).font(10).weight("semibold").color(color),
    Spacer(),
    Text(count).font(10).monospaced().color("tertiary"),
  ]).paddingHorizontal(10);
}

sidebar(() =>
  VStack({ spacing: 3 }, [
    HStack({ spacing: 6 }, [
      Text("Work").font(14).weight("semibold"),
      Text(() => (needsCount() > 0 ? "NEEDS YOU " + needsCount() : ""))
        .font(10).weight("semibold").color(ORANGE),
      Spacer(),
    ]).paddingHorizontal(10).paddingVertical(4),
    ForEach({ items: entries, key: (e) => e.id }, (e) =>
      VStack({ spacing: 0 }, [
        ForEach(
          { items: () => (e().kind === "header" ? [e()] : []), key: (x) => x.id },
          (h) => header(() => h().label, () => String(h().total ?? h().count), "tertiary").paddingVertical(3)
        ),
        ForEach(
          { items: () => (e().kind === "ws" ? [e()] : []), key: (x) => x.id },
          (x) => row(() => x().ws)
        ),
      ])
    ),
    Spacer(),
  ]).paddingHorizontal(6),
  { surface: "glass" }
)
