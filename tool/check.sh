#!/bin/bash
# Everything a change has to pass: format, analysis, tests, full coverage.
set -euo pipefail
cd "$(dirname "$0")/.."
dart format --output=none --set-exit-if-changed bin lib test tool
flutter analyze
flutter test --coverage
dart run tool/coverage.dart
