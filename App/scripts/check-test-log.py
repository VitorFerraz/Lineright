#!/usr/bin/env python3
"""Fails when `swift test` was green because tests did not run.

    swift test 2>&1 | tee test.log; scripts/check-test-log.py test.log [--without-browsers]
"""
import re, sys

log = open(sys.argv[1], encoding="utf-8", errors="replace").read()
browsers = "--without-browsers" not in sys.argv

# These need the 2.6 GB model or a benchmark server.
MAY_SKIP = {"BilingualTests testLocalCorpus", "ModelStoreTests testPinnedModelImport",
            "WritingReviewTests testNativeReview", "WritingReviewTests testSyntheticWritingBench"}
MINIMUM = {"ExclusionTests": 12, "WidgetPolicyTests": 4, "EngineE2ETests": 21}
if browsers:
    MINIMUM |= {"ChromeE2ETests": 5, "SafariE2ETests": 5}

results = re.findall(r"Test Case '-\[\w+\.(\w+) (\w+)\]' (passed|failed|skipped)", log)
problems = [f"failed: {suite} {test}" for suite, test, result in results if result == "failed"]
for suite, minimum in MINIMUM.items():
    ran = sum(1 for s, _, result in results if s == suite and result == "passed")
    if ran < minimum:
        problems.append(f"{suite}: {ran} passed, expected at least {minimum}")
for suite, test, result in results:
    if result == "skipped" and f"{suite} {test}" not in MAY_SKIP and (browsers or suite not in ("ChromeE2ETests", "SafariE2ETests")):
        problems.append(f"skipped: {suite} {test}")
print(f"{sum(r == 'passed' for *_, r in results)} passed, {sum(r == 'skipped' for *_, r in results)} skipped")
if problems:
    sys.exit("\n".join(problems))
