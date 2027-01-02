#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Purpose: Contract checks for the thin AI review caller workflow.

load "../../../helpers/common"

WORKFLOW=""

setup() {
	WORKFLOW="$(repo_root)/.github/workflows/ai-review.yml"
}

teardown() {
	teardown_temp_dir
}

# Full pull_request types list as a YAML key (not a comment).
_has_full_types_list() {
	local types_re
	types_re='^[[:space:]]+types: \[opened, synchronize,'
	types_re+=' reopened, ready_for_review\][[:space:]]*$'
	grep -E "$types_re" "$WORKFLOW"
}

@test "ai-review workflow follows the pinned reusable without a tooling override" {
	run grep -E '^[[:space:]]+uses: lgtm-hq/lgtm-ci/\.github/workflows/reusable-ai-review\.yml@[0-9a-f]{40} ' "$WORKFLOW"
	[ "$status" -eq 0 ]
	run grep -E '^[[:space:]]+tooling-ref:' "$WORKFLOW"
	[ "$status" -eq 1 ]
}

@test "ai-review workflow forwards model and max-cost from repo vars" {
	# Keys only — a comment containing the expression must not pass.
	run grep -E '^[[:space:]]+model: \$\{\{ vars\.LINTRO_AI_MODEL \}\}[[:space:]]*$' \
		"$WORKFLOW"
	[ "$status" -eq 0 ]
	run grep -E \
		'^[[:space:]]+max-cost-usd: \$\{\{ vars\.LINTRO_AI_MAX_COST_USD \}\}[[:space:]]*$' \
		"$WORKFLOW"
	[ "$status" -eq 0 ]
}

@test "ai-review workflow is same-repo only and grants actions read" {
	run grep -F "github.event.pull_request.head.repo.full_name == github.repository" \
		"$WORKFLOW"
	[ "$status" -eq 0 ]
	# Permission key only — a comment containing "actions: read" must not pass.
	run grep -E '^[[:space:]]+actions: read[[:space:]]*$' "$WORKFLOW"
	[ "$status" -eq 0 ]
	run grep -E '^[[:space:]]+contents: read[[:space:]]*$' "$WORKFLOW"
	[ "$status" -eq 0 ]
	run grep -E '^[[:space:]]+pull-requests: read[[:space:]]*$' "$WORKFLOW"
	[ "$status" -eq 0 ]
	run grep -E '^permissions: \{\}[[:space:]]*$' "$WORKFLOW"
	[ "$status" -eq 0 ]
}

@test "ai-review workflow enumerates the review-app and provider secrets" {
	local secret
	for secret in \
		LINTRO_REVIEW_APP_ID \
		LINTRO_REVIEW_APP_PRIVATE_KEY \
		CODEX_AUTH_JSON \
		CLAUDE_CODE_OAUTH_TOKEN \
		OPENAI_API_KEY \
		CODEX_API_KEY \
		CURSOR_API_KEY; do
		run grep -E "^[[:space:]]+${secret}:" "$WORKFLOW"
		[ "$status" -eq 0 ]
	done
}

@test "ai-review workflow uses the review-specific Anthropic secret" {
	run grep -E '^[[:space:]]+ANTHROPIC_API_KEY: \$\{\{ secrets\.ANTHROPIC_REVIEW_API_KEY \}\}$' "$WORKFLOW"
	[ "$status" -eq 0 ]
}

@test "ai-review workflow includes ready_for_review and cancels superseded PR reviews" {
	run _has_full_types_list
	[ "$status" -eq 0 ]
	run grep -E '^concurrency:$' "$WORKFLOW"
	[ "$status" -eq 0 ]
	run grep -F 'ai-review-caller-${{ github.workflow_ref }}' "$WORKFLOW"
	[ "$status" -eq 0 ]
	run grep -F 'github.event.pull_request.number ||' "$WORKFLOW"
	[ "$status" -eq 0 ]
	run grep -Fx "  cancel-in-progress: \${{ github.event_name == 'pull_request' }}" "$WORKFLOW"
	[ "$status" -eq 0 ]
}

@test "ai-review contract ignores ready_for_review outside the types list" {
	setup_temp_dir
	WORKFLOW="$TEST_TEMP_DIR/ai-review.yml"
	cat >"$WORKFLOW" <<'EOF'
# ready_for_review
"on":
  pull_request:
    types: [opened, synchronize, reopened]
EOF
	run _has_full_types_list
	[ "$status" -ne 0 ]
}

@test "ai-review contract ignores actions: read in comments" {
	setup_temp_dir
	WORKFLOW="$TEST_TEMP_DIR/ai-review.yml"
	cat >"$WORKFLOW" <<'EOF'
      # actions: read lets the reusable download artifacts
      contents: read
EOF
	run grep -E '^[[:space:]]+actions: read[[:space:]]*$' "$WORKFLOW"
	[ "$status" -ne 0 ]
}

@test "ai-review contract ignores model and types list in comments" {
	setup_temp_dir
	WORKFLOW="$TEST_TEMP_DIR/ai-review.yml"
	cat >"$WORKFLOW" <<'EOF'
# model: ${{ vars.LINTRO_AI_MODEL }}
# max-cost-usd: ${{ vars.LINTRO_AI_MAX_COST_USD }}
# types: [opened, synchronize, reopened, ready_for_review]
permissions: {}
jobs:
  ai-review:
    permissions:
      contents: read
EOF
	run grep -E '^[[:space:]]+model: \$\{\{ vars\.LINTRO_AI_MODEL \}\}[[:space:]]*$' \
		"$WORKFLOW"
	[ "$status" -ne 0 ]
	run grep -E \
		'^[[:space:]]+max-cost-usd: \$\{\{ vars\.LINTRO_AI_MAX_COST_USD \}\}[[:space:]]*$' \
		"$WORKFLOW"
	[ "$status" -ne 0 ]
	run _has_full_types_list
	[ "$status" -ne 0 ]
	run grep -E '^permissions: \{\}[[:space:]]*$' "$WORKFLOW"
	[ "$status" -eq 0 ]
}
