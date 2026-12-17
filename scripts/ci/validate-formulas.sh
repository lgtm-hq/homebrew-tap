#!/usr/bin/env bash
# validate-formulas.sh - Validate the Homebrew formulas in this tap
#
# Performs: style checking, source installation, strict audit, and verification
#
# Environment:
#   FORMULAS  Optional space-separated formula names to validate; unset or
#             empty validates every formula under Formula/.

set -euo pipefail

# Read formulae from the on-disk local tap rather than the Homebrew API so the
# copied test tap is loaded.
export HOMEBREW_NO_INSTALL_FROM_API=1
# Recent Homebrew requires explicit tap trust before loading formulae from a
# non-official tap. This local test tap is built from the repo under test, so
# disable the interactive trust gate for the validation run.
# See https://docs.brew.sh/Tap-Trust
export HOMEBREW_NO_REQUIRE_TAP_TRUST=1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh disable=SC1091 # Dynamic SCRIPT_DIR source is intentional; lintro issue #928 tracks ShellCheck source-path support.
source "$SCRIPT_DIR/lib/common.sh"
# shellcheck source=lib/local-tap.sh disable=SC1091 # Dynamic SCRIPT_DIR source is intentional; lintro issue #928 tracks ShellCheck source-path support.
source "$SCRIPT_DIR/lib/local-tap.sh"

REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# brew audit --strict --online findings that are known and accepted: one
# finding substring per line, e.g.
#   AUDIT_ACCEPTED_WARNINGS="${AUDIT_ACCEPTED_WARNINGS-Version 'v' not found in URL}"
# Any finding not listed fails the run (lgtm-hq/homebrew-tap#471). Keep the
# list short and justify each entry. The environment may pre-set the list
# (tests, local experiments); the default is empty.
AUDIT_ACCEPTED_WARNINGS="${AUDIT_ACCEPTED_WARNINGS-}"
export AUDIT_ACCEPTED_WARNINGS

# Show environment info
log_info "Environment:"
sw_vers 2>/dev/null || true
brew --version 2>/dev/null || true
ruby --version 2>/dev/null || true
echo ""

# Find formulas
shopt -s nullglob
formulas=("$REPO_ROOT"/Formula/*.rb)
if [[ ${#formulas[@]} -eq 0 ]]; then
	log_error "No formulas found in $REPO_ROOT/Formula"
	exit 1
fi

# FORMULAS narrows the run to the named formulas (space-separated), as chosen
# by detect-formula-changes.sh for a push, pull request or merge-group entry
# (#661). Unset or empty validates every formula (shared-file changes,
# dispatch, scheduled validation).
FORMULAS="${FORMULAS:-}"
# `read` stops at the first newline, so a value with a newline or any other
# control character would silently drop names. Refuse it before installing.
if [[ "$FORMULAS" =~ [[:cntrl:]] ]]; then
	log_error "FORMULAS must be space-separated names on one line, without control characters"
	exit 1
fi
read -r -a requested <<<"$FORMULAS"
if [[ ${#requested[@]} -gt 0 ]]; then
	formulas=()
	for name in "${requested[@]}"; do
		if [[ ! "$name" =~ ^[a-z0-9][a-z0-9+_.@-]*$ ]] ||
			[[ ! -f "$REPO_ROOT/Formula/$name.rb" ]]; then
			log_error "Requested formula not found: Formula/$name.rb"
			exit 1
		fi
		formulas+=("$REPO_ROOT/Formula/$name.rb")
	done
	log_info "Validating selected formulas: ${requested[*]}"
else
	log_info "Validating every formula"
fi

# Style check
log_info "Running brew style on formula files..."
for formula in "${formulas[@]}"; do
	log_info "  Style: $formula"
	brew style "$formula"
done
echo ""

# Set up local tap and register cleanup
setup_local_tap "$REPO_ROOT"
register_tap_cleanup
echo ""

# Install and verify each formula in an isolated install -> audit -> verify ->
# brew test -> uninstall sequence. lintro and lintro-full declare
# conflicts_with each other (both provide the lintro binary), so a formula
# left installed makes brew refuse the next install (#144). brew test runs
# each formula's `test do` block so broken test blocks fail validation
# instead of surfacing only on end-user systems (#145).
log_info "Installing from source for smoke test..."
for formula in "${formulas[@]}"; do
	formula_name="$(basename "$formula" .rb)"
	if ! install_local_formula "$formula_name"; then
		log_error "Validation failed: ${formula_name} does not install"
		exit 1
	fi
	if ! audit_local_formula "$formula_name" ||
		! verify_formula "$formula_name" ||
		! brew_test_formula "$formula_name"; then
		uninstall_local_formula "$formula_name" || true
		exit 1
	fi
	uninstall_local_formula "$formula_name" || exit 1
done
echo ""

log_success "Validation completed successfully."
