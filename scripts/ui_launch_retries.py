"""List cases eligible for one rebooted-simulator retry after an XCTest infrastructure failure."""

import argparse
import json
import re
from pathlib import Path


LAUNCH_FAILURE = re.compile(
    r"Failed to get background assertion for target app with pid \d+: Timed out while acquiring background assertion\.?"
)
AUDIT_TIMEOUT = (
    'failed: caught error: "Error Domain=com.apple.xcode.xctest.accessibilityAudit '
    'Code=-56 "Audit failed to complete in time" '
    'UserInfo={NSLocalizedDescription=Audit failed to complete in time}"'
)


def classify_failures(summary):
    if summary.get("result") != "Failed" or not summary.get("testFailures"):
        return [], ["Missing XCTest failure details"]

    retryable = set()
    assertions = set()
    incomplete = False
    for failure in summary["testFailures"]:
        identifier = failure.get("testIdentifierString", "")
        message = failure.get("failureText", "").strip()
        if not re.fullmatch(r"\w+/test\w+\(\)", identifier):
            incomplete = True
        elif LAUNCH_FAILURE.fullmatch(message) or message == AUDIT_TIMEOUT:
            retryable.add(identifier)
        else:
            assertions.add(identifier)

    blocking = sorted(assertions)
    if incomplete or len(retryable | assertions) != summary.get("failedTests"):
        blocking.append("Incomplete XCTest failure inventory")
    return sorted(retryable - assertions), blocking


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("summary", type=Path)
    parser.add_argument("--blocking-report", type=Path)
    args = parser.parse_args()
    retry, blocking = classify_failures(json.loads(args.summary.read_text()))
    if args.blocking_report:
        args.blocking_report.write_text("".join(f"{entry}\n" for entry in blocking))
    elif blocking:
        # A caller that only reads stdout cannot distinguish a mixed failure.
        retry = []
    for identifier in retry:
        print(identifier)
