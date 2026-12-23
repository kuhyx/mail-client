#!/bin/bash
# Everything a change has to pass: format, analysis, tests, full coverage.
set -euo pipefail
cd "$(dirname "$0")/.."
dart format --output=none --set-exit-if-changed bin lib test tool
flutter analyze
flutter test --coverage
dart run tool/coverage.dart

export COVERAGE_FILE=coverage/.python
coverage run --include=scripts/mail_setup.py -m unittest discover -s test/scripts
coverage report --show-missing --fail-under=100
