#!/usr/bin/env bash
# The PR update watcher's GitHub reads: the gh calls whose failures it has to
# tell apart, and the Node snippets that read their JSON (Git Bash has no jq).
# Sourced by watch_pr_updates.sh after lib.sh, watch_lib.sh and its $scratch
# dir exist; $scratch/gh_err holds the stderr of the last gh_quiet.

PER_PAGE=100

READ_STDIN='const data = JSON.parse(require("fs").readFileSync(0, "utf8"));'
# An entry without an updatedAt would print "undefined", which compares as newer
# than any time for ever; it is left out, and how many were is the only stderr.
# A missing mergeable, author or base prints as -: bash's read folds empty tab
# columns together, and whitespace in a value would shift the columns after it.
# The checks columns (see open_prs_of) read statusCheckRollup as classify.jq's
# check_states does. A name or link comes from whoever runs the check, and goes
# to an unattended session: a name loses its control characters and is cut at
# 100 characters, and a link is kept only when it is on https://github.com/.
PARSE_PR_LIST="$READ_STDIN"'
const kept = data.filter((pr) => pr && typeof pr.updatedAt === "string" && pr.updatedAt);
const word = (value) => (typeof value === "string" && value.replace(/\s/g, "")) || "-";
const text = (value) => (typeof value === "string" ? value.replace(/[\u0000-\u001f\u007f]+/g, " ").trim().slice(0, 100) : "");
const link = (value) => (typeof value === "string" && /^https:\/\/github\.com\/[^\s\u0000-\u001f\u007f]+$/.test(value) ? value : "");
const FAILED = ["FAILURE", "ERROR", "TIMED_OUT", "STARTUP_FAILURE", "ACTION_REQUIRED"];
const checks = (pr) => {
  const head = word(pr.headRefOid);
  let running = 0;
  const failed = [];
  for (const c of Array.isArray(pr.statusCheckRollup) ? pr.statusCheckRollup : []) {
    if (!c) continue;
    const status = c.__typename === "StatusContext" ? c.state || "PENDING"
      : (c.status || "COMPLETED") !== "COMPLETED" ? "PENDING" : c.conclusion || "";
    if (status === "PENDING" || status === "EXPECTED") running++;
    if (!FAILED.includes(status)) continue;
    const name = text(c.__typename === "StatusContext" ? c.context : c.name) || "unnamed";
    const status_context = c.__typename === "StatusContext";
    const url = link(status_context ? c.targetUrl : c.detailsUrl);
    // A job link names one run; one integration often gives all its statuses one link.
    const key = !status_context && url ? url : name + "@" + (url || head);
    failed.push([key, name, url].join("\u001f"));
  }
  return [head, running, failed.join("\u001e") || "-"];
};
if (kept.length < data.length) process.stderr.write(String(data.length - kept.length));
process.stdout.write(kept.map((pr) => [pr.number, pr.updatedAt, word(pr.mergeable),
  word(pr.author && pr.author.login), word(pr.baseRefName), word(pr.mergeStateStatus), ...checks(pr)].join("\t") + "\n").join(""));'
# "<count>\t<summary>" of a PR's unresolved review threads, the summary naming
# the first MAX_NAMED_THREADS as "<author> at <path>:<line>". The values come
# from whoever commented, so they lose control characters and are cut short.
PARSE_THREADS="$READ_STDIN"'
const MAX_NAMED_THREADS = 3;
const text = (value, max) => (typeof value === "string" ? value.replace(/[\u0000-\u001f\u007f]+/g, " ").trim().slice(0, max) : "");
const pr = data && data.data && data.data.repository && data.data.repository.pullRequest;
if (!pr || !pr.reviewThreads || !Array.isArray(pr.reviewThreads.nodes)) throw new Error("no reviewThreads in the answer");
const open = pr.reviewThreads.nodes.filter((t) => t && t.isResolved === false);
const named = open.slice(0, MAX_NAMED_THREADS).map((t) => {
  const first = t.comments && Array.isArray(t.comments.nodes) && t.comments.nodes[0];
  const who = text(first && first.author && first.author.login, 40) || "someone";
  const line = t.line || t.originalLine;
  const where = text(t.path, 120);
  return where ? who + " at " + where + (line ? ":" + line : "") : who;
});
if (open.length > MAX_NAMED_THREADS) named.push(open.length - MAX_NAMED_THREADS + " more");
const list = named.length > 1 ? named.slice(0, -1).join(", ") + " and " + named[named.length - 1] : named.join("");
process.stdout.write(open.length + "\t" + list + "\n");'
THREADS_QUERY='query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) { pullRequest(number: $number) {
    reviewThreads(first: 100) { nodes { isResolved path line originalLine
      comments(first: 1) { nodes { author { login } } } } } } } }'
PARSE_PR_VIEW="$READ_STDIN"'
process.stdout.write((data.state || "") + "\t" + ((data.author && data.author.login) || "") + "\t" + ((data.mergedBy && data.mergedBy.login) || "") + "\n");'
PARSE_CLOSER="$READ_STDIN"'
const closed = data.filter((e) => e && e.event === "closed").pop();
process.stdout.write(((closed && closed.actor && closed.actor.login) || "") + "\n");'

# What gh's stderr says about a repository GitHub would not resolve. It is also
# the answer for a private repository the current gh account cannot see (after
# `gh auth switch`, a lost scope or org access), so it never means "gone".
REPO_UNRESOLVED='Could not resolve to a Repository'
# What gh's stderr says about a PR that does not exist in a repository it can
# read (`gh pr view` on a missing number says the first).
PR_MISSING='could not resolve to a pullrequest|no pull requests? found'

# Runs gh with its stderr kept in $scratch/gh_err, for the caller to judge: an
# unreachable repository is logged once per outage, not on every pass.
gh_quiet() {
  gh "$@" 2>"$scratch/gh_err" </dev/null
}

# gh's stderr from the last gh_quiet, on one line.
gh_why() {
  tr '\n' ' ' <"$scratch/gh_err" | sed 's/ *$//'
}

# Appends gh's stderr from the last gh_quiet to the log, as gh would have.
gh_log_err() {
  cat "$scratch/gh_err" >>"$LOG"
}

# "<n>\t<updatedAt>\t<mergeable>\t<author>\t<base branch>\t<merge state>\t<head sha>\t<running>\t<failed>"
# for each open PR of a repository; mergeable is MERGEABLE, CONFLICTING or
# UNKNOWN (GitHub works it out lazily, so UNKNOWN is common right after a push
# to the base branch). The merge state is GitHub's mergeStateStatus: CLEAN,
# BLOCKED (a rule such as an approval or resolved threads is missing), BEHIND,
# DIRTY, UNSTABLE, HAS_HOOKS, DRAFT or UNKNOWN. <running> counts the checks not finished yet; <failed>
# is - or the failed checks, split by \x1e, each "<key>\x1f<name>\x1f<link>":
# the key is a check run's job link, else "<name>@<link>" for a commit status,
# else "<name>@<head sha>", and the link may be empty. Status 2 when GitHub
# would not resolve the repository, 1 when gh fails otherwise, 4 when the list
# had PRs without an updatedAt: those are left out, so the list is not complete.
# Each such repository goes into $scratch/no_updated_at, logged once a pass.
open_prs_of() {
  local list parsed skipped
  if ! list=$(gh_quiet pr list --repo "$1" --state open --limit "$MAX_OPEN_PRS" --json number,updatedAt,mergeable,author,baseRefName,mergeStateStatus,headRefOid,statusCheckRollup); then
    grep -q "$REPO_UNRESOLVED" "$scratch/gh_err" && return 2
    gh_log_err
    return 1
  fi
  gh_log_err
  if ! parsed=$(printf '%s' "$list" | node -e "$PARSE_PR_LIST" 2>"$scratch/parse_err"); then
    cat "$scratch/parse_err" >>"$LOG"
    return 1
  fi
  [ -n "$parsed" ] && printf '%s\n' "$parsed"
  skipped=$(cat "$scratch/parse_err")
  [ -n "$skipped" ] || return 0
  case "$skipped" in
    *[!0-9]*)
      printf '%s\n' "$skipped" >>"$LOG"
      return 0
      ;;
  esac
  printf '%s (%s)\n' "$1" "$skipped" >>"$scratch/no_updated_at"
  return 4
}

# One log line for the repositories whose open list had PRs without an updatedAt.
log_no_updated_at() {
  [ -s "$scratch/no_updated_at" ] || return 0
  log "gh pr list gave open PRs without an updatedAt, left out of this pass (PRs each): $(paste -sd, "$scratch/no_updated_at" | sed 's/,/, /g')"
}

# "<STATE>\t<author>\t<merged by>" of a PR. Status 3 when GitHub says there is no such PR,
# 2 when it would not resolve the repository, 1 when gh fails otherwise.
pr_state() {
  local view
  if ! view=$(gh_quiet pr view "$2" --repo "$1" --json state,author,mergedBy); then
    grep -qiE "$PR_MISSING" "$scratch/gh_err" && return 3
    grep -q "$REPO_UNRESOLVED" "$scratch/gh_err" && return 2
    gh_log_err
    return 1
  fi
  gh_log_err
  printf '%s' "$view" | node -e "$PARSE_PR_VIEW" 2>>"$LOG"
}

# "<count>\t<summary>" of a PR's unresolved review threads (PARSE_THREADS). One
# GraphQL call; fails when gh does or the answer cannot be read.
unresolved_threads_of() {
  local answer
  answer=$(gh api graphql -f query="$THREADS_QUERY" -f owner="${1%%/*}" -f name="${1#*/}" -F number="$2" 2>>"$LOG" </dev/null) || return 1
  printf '%s' "$answer" | node -e "$PARSE_THREADS" 2>>"$LOG"
}

# Who closed a PR: the actor of its last "closed" timeline event, or nothing.
closer_of() {
  local timeline
  timeline=$(gh api "repos/$1/issues/$2/timeline?per_page=$PER_PAGE" 2>>"$LOG" </dev/null) || return 1
  printf '%s' "$timeline" | node -e "$PARSE_CLOSER" 2>>"$LOG" || echo ""
}
