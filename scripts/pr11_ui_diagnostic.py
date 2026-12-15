"""One hosted observation on the PR 11 diagnostic branch. No dispatch inputs or retries."""
import hashlib
import json
import os
import platform
import plistlib
import re
import shutil
import subprocess as sp
from pathlib import Path

BASE = "4028dd7eee111e5fb30d178cec803b92792d68dd"
BRANCH = "codex/pr11-ui-diagnostics-4028dd7"
SWIFT = {
    "MyFitPlateUITests/BuffetUITests.swift": "fa8288cf37184fb0d22df8b47b06b350a42e5013ea9c4dd6fafea5647d38f475",
    "MyFitPlateUITests/WaveFourDailyTasksUITests.swift": "b41ae7371d937fb87a8d28a5f3cd39f5a79f6ede571214876c64a8f2ac2fabce",
}
LOCK = "MyFitPlate.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
LOCK_SHA = "63076f5b18ea17dcb69f5674b9be51b0c7f4efba9ce50ac200a5f297a1658489"
SUSHI = "BuffetUITests/testFavoriteSushiRoundReviewRepeatAndUndo"
ORIGINAL = "WaveFourDailyTasksUITests/testTechniqueStepsOpenOfflineAndReturnWithoutChangingTheSet"
TAP = "WaveFourDailyTasksUITests/testTechniqueReadyTap"
PRESS = "WaveFourDailyTasksUITests/testTechniqueReadyPress100ms"
PLAN = [("control", SUSHI), ("control", ORIGINAL)] + [
    ("diagnostic", case) for case in (SUSHI, ORIGINAL, TAP, PRESS, PRESS, TAP)
]
PROVIDERS = ("FATSECRET_PROXY_URL", "OPENAI_API_KEY", "USDA_API_KEY")
FLAGS = dict(FIREBASE_ANALYTICS_COLLECTION_ENABLED=False, FIREBASE_ANALYTICS_COLLECTION_DEACTIVATED=True,
             FirebaseCrashlyticsCollectionEnabled=False, FirebaseDataCollectionDefaultEnabled=False,
             FirebaseSessionsEnabled=False)
DEMO = dict(API_KEY="A" + "0" * 38, GOOGLE_APP_ID="1:000000000000:ios:0000000000000000000000",
            GCM_SENDER_ID="000000000000", PLIST_VERSION="1", BUNDLE_ID="MyFitPlate.CalorieBeta",
            PROJECT_ID="demo-local-audit", IS_ADS_ENABLED=False, IS_ANALYTICS_ENABLED=False,
            IS_APPINVITE_ENABLED=False, IS_GCM_ENABLED=False, IS_SIGNIN_ENABLED=False)


def require(ok, reason):
    if not ok:
        raise RuntimeError(reason)


def save(path, value):
    path.write_text(json.dumps(value, indent=2) + "\n")


def output(*args):
    return sp.check_output(args, text=True).strip()


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def select_host(report, evidence):
    report.update(arch=platform.machine(), macOS=output("sw_vers", "-productVersion"),
                  macBuild=output("sw_vers", "-buildVersion"))
    save(evidence / "host.json", report)
    require(report["arch"] == "arm64" and report["macOS"].startswith("15."), "Need macOS 15 arm64")
    for app in ("Xcode_26.3.app", "Xcode_26.3.0.app"):
        developer = Path("/Applications") / app / "Contents/Developer"
        if developer.is_dir():
            os.environ["DEVELOPER_DIR"] = str(developer)
            break
    else:
        raise RuntimeError("Hosted image lacks Xcode 26.3. Will not use latest-stable.")
    version = output("xcodebuild", "-version")
    report.update(developer=str(developer), xcode=version)
    save(evidence / "host.json", report)
    require(re.fullmatch(r"Xcode 26\.3(?:\.0)?\nBuild version 17C529", version), "Need Xcode 26.3 (17C529)")
    runtimes = json.loads(output("xcrun", "simctl", "list", "runtimes", "-j"))["runtimes"]
    runtime = "com.apple.CoreSimulator.SimRuntime.iOS-26-2"
    report["installed_iOS"] = [[r["identifier"], r.get("buildversion"), r["isAvailable"]]
                               for r in runtimes if ".iOS-" in r["identifier"]]
    save(evidence / "host.json", report)
    require([runtime, "23C54", True] in report["installed_iOS"], "Need iOS 26.2 (23C54). No runtime download.")
    devices = json.loads(output("xcrun", "simctl", "list", "devices", "available", "-j"))["devices"]
    matches = [d for d in devices.get(runtime, []) if d["name"] == "iPhone 16"
               and d.get("deviceTypeIdentifier") == "com.apple.CoreSimulator.SimDeviceType.iPhone-16"]
    require(len(matches) == 1, "Need one available iPhone 16 on iOS 26.2 (23C54)")
    device = matches[0]["udid"]
    report.update(device=device, model="iPhone 16", runtime=runtime, build="23C54",
                  swift=output("xcrun", "swiftc", "--version"))
    save(evidence / "host.json", report)
    print(json.dumps(report), flush=True)
    sp.run(["xcrun", "simctl", "bootstatus", device, "-b"], check=True)
    return device


def stage(src):
    require(output("git", "log", "-1", "--format=%P") == BASE, "Unexpected release parent")
    expected = set(SWIFT) | {".github/workflows/pr11-ui-diagnostic.yml", "scripts/pr11_ui_diagnostic.py"}
    require(set(output("git", "diff", "--name-only", BASE, "HEAD").splitlines()) == expected,
            "Unexpected diagnostic diff")
    sp.run(["git", "diff", "--exit-code", "--quiet", "HEAD"], check=True)
    require(all(digest(Path(k)) == v for k, v in SWIFT.items()), "Unreviewed Swift changes")
    # Build only a private copy. Never copy the service configuration from the checkout.
    for name in output("git", "ls-files", "-z").rstrip("\0").split("\0"):
        file = Path(name)
        if file.name in (".firebaserc", "GoogleService-Info.plist") or file.suffix == ".xcconfig":
            continue
        require(file.is_file() and not file.is_symlink(), "Unexpected source entry")
        dest = src / file
        dest.parent.mkdir(parents=True, exist_ok=True)
        if name in SWIFT:
            dest.write_bytes(sp.check_output(["git", "show", BASE + ":" + name]))
        else:
            shutil.copy2(file, dest)
    require(digest(src / LOCK) == LOCK_SHA, "Release lock changed")
    (src / "secrets.xcconfig").write_text("".join(k + " =\n" for k in PROVIDERS))
    (src / "CalorieBeta/GoogleService-Info.plist").write_bytes(plistlib.dumps(DEMO))
    info = src / "CalorieBeta/Info.plist"
    info.write_bytes(plistlib.dumps({**plistlib.loads(info.read_bytes()), **FLAGS}))


def verify_host(products):
    app = products / "Debug-iphonesimulator/MyFitPlate.app"
    config = app / "GoogleService-Info.plist"
    info = plistlib.loads((app / "Info.plist").read_bytes())
    require(list(app.rglob("GoogleService-Info*.plist")) == [config]
            and plistlib.loads(config.read_bytes()) == DEMO
            and info.get("CFBundleSupportedPlatforms") == ["iPhoneSimulator"]
            and info.get("CFBundleIdentifier") == DEMO["BUNDLE_ID"]
            and all(info.get(k) is v for k, v in FLAGS.items()) and not any(info.get(k) for k in PROVIDERS),
            "Unexpected simulator host configuration. No test launch.")
    plans = list(products.glob("*.xctestrun"))
    require(len(plans) == 1, "Expected one test descriptor")
    groups = plistlib.loads(plans[0].read_bytes())["TestConfigurations"]
    require(len(groups) == 1, "Unexpected test plan")
    ui = [t for t in groups[0]["TestTargets"] if t["BlueprintName"] == "MyFitPlateUITests"]
    require(len(ui) == 1 and ui[0]["IsUITestBundle"]
            and ui[0]["UITargetAppPath"] == "__TESTROOT__/Debug-iphonesimulator/MyFitPlate.app"
            and ui[0]["TestHostPath"] == "__TESTROOT__/Debug-iphonesimulator/MyFitPlateUITests-Runner.app"
            and ui[0]["TestBundlePath"] == "__TESTHOST__/PlugIns/MyFitPlateUITests.xctest",
            "Unexpected test host or runner")
    return plans[0]


def cases(node):
    if isinstance(node, dict):
        if node.get("nodeType") == "Test Case":
            yield node["nodeIdentifier"], node["result"]
        for child in node.values():
            yield from cases(child)
    elif isinstance(node, list):
        for child in node:
            yield from cases(child)


def evaluate(selector, summary, tests, exit_code):
    devices = [item["device"] for item in summary["devicesAndConfigurations"]]
    actual = [(d["modelName"], d["osVersion"], d["osBuildNumber"], d["architecture"]) for d in devices]
    require(actual == [("iPhone 16", "26.2", "23C54", "arm64")], "Unexpected test destination")
    observed = list(cases(tests))
    require(len(observed) == 1 and observed[0][0] == selector + "()" and summary["totalTestCount"] == 1,
            "Missing, duplicate or unrelated case")
    counts = [summary[k] for k in ("passedTests", "failedTests", "skippedTests", "expectedFailures")]
    if exit_code == 0 and counts == [1, 0, 0, 0] and observed[0][1] == summary["result"] == "Passed":
        return "passed"
    return "skipped" if summary["skippedTests"] else "failed"


def check_attachments(files, row, selector):
    manifest = json.loads((files / "manifest.json").read_bytes())
    entries = [a for test in manifest for a in test["attachments"]]
    observations = []
    for entry in entries:
        path = files / entry["exportedFileName"]
        require(path.resolve().parent == files.resolve() and path.is_file() and path.stat().st_size > 0,
                "Empty or missing exported attachment")
        if "-observation" in entry["suggestedHumanReadableName"]:
            observations.append(json.loads(path.read_bytes()))
    row["attachmentCount"] = len(entries)
    if selector in (TAP, PRESS):
        row["observationCount"] = len(observations)
        if observations:
            observation = observations[0]
            require(len(observations) == 1 and observation["contact"] == (
                "readyTap" if selector == TAP else "readyPress100ms"), "Unexpected contact record")
            row["observation"] = observation
        elif row["result"] == "passed":
            raise RuntimeError("Missing matched contact record")
    if row["result"] == "passed":
        require(any(a["suggestedHumanReadableName"].endswith(".png") for a in entries), "Missing screenshot")


def collect(bundle, dest, selector, row):
    # Keep the test-only native bundle. An export failure must never replace the test verdict.
    tool = ["xcrun", "xcresulttool"]
    issues = row["evidenceErrors"] = []
    for kind in ("summary", "tests", "activities"):
        extra = ["--test-id", selector + "()"] if kind == "activities" else []
        with (dest / (kind + ".json")).open("xb") as f:
            status = sp.run(tool + ["get", "test-results", kind, "--path", bundle] + extra, stdout=f)
        if status.returncode:
            issues.append(kind)
    files = dest / "attachments"
    if sp.run(tool + ["export", "attachments", "--path", bundle, "--output-path", files]).returncode:
        issues.append("attachments")
    summary = json.loads((dest / "summary.json").read_bytes())
    row["reported"] = {key: summary.get(key) for key in
                       ("result", "passedTests", "failedTests", "skippedTests", "expectedFailures")}
    row["result"] = evaluate(selector, summary, json.loads((dest / "tests.json").read_bytes()), row["exit"])
    if summary["failedTests"]:
        with (dest / "retry-class-only.txt").open("xb") as f:
            sp.run(["python3", "-IB", "scripts/ui_launch_retries.py", dest / "summary.json",
                    "--blocking-report", dest / "blocking.txt"], stdout=f, check=True)
    check_attachments(files, row, selector)


def paired(a, b):
    x, y = a.get("observation"), b.get("observation")
    if not x or not y:
        return "incomplete"
    if not all(x[k] == y[k] for k in ("target", "point", "before")):
        return "different geometry"
    return "matched"


def main():
    require(os.getenv("GITHUB_ACTIONS") == "true" and os.getenv("GITHUB_EVENT_NAME") == "push"
            and os.getenv("GITHUB_REPOSITORY") == "PeteAndrews1289/MyFitPlate"
            and os.getenv("GITHUB_REF") == "refs/heads/" + BRANCH, "Wrong diagnostic event or branch")
    temp = Path(os.environ["RUNNER_TEMP"])
    evidence = temp / "pr11-evidence"
    evidence.mkdir()
    head = os.environ["GITHUB_SHA"]
    report = dict(parent=BASE, head=head, run=os.environ["GITHUB_RUN_ID"], attempt=os.environ["GITHUB_RUN_ATTEMPT"])
    ledger = [dict(trial=i, source=source, revision=BASE if source == "control" else head,
                   selector="MyFitPlateUITests/" + case, result="not run")
              for i, (source, case) in enumerate(PLAN, 1)]
    save(evidence / "trials.json", ledger)
    # No GitHub token, provider secrets or inherited build overrides in compiler/test processes.
    for key in list(os.environ):
        if key not in {"PATH", "HOME", "LANG", "USER", "LOGNAME", "TMPDIR", "SHELL", "CI"}:
            del os.environ[key]
    os.environ["MYFITPLATE_EMULATOR_TESTS"] = "NO"
    require(head == output("git", "rev-parse", "HEAD"), "Unexpected checkout")
    device = select_host(report, evidence)
    src = temp / "pr11-synthetic"
    src.mkdir()
    stage(src)
    dd = temp / "pr11-dd"
    common = ["xcodebuild", "-destination", "platform=iOS Simulator,id=" + device,
              "-jobs", "1", "-parallel-testing-enabled", "NO",
              "-maximum-concurrent-test-simulator-destinations", "1"]
    for source in ("control", "diagnostic"):
        if source == "diagnostic":
            for name in SWIFT:
                shutil.copyfile(name, src / name)
        meta = dict(source=source, files={name: digest(src / name) for name in SWIFT}, lock=digest(src / LOCK))
        require(meta["lock"] == LOCK_SHA, "Dependency drift before build")
        if source == "diagnostic":
            require(meta["files"] == SWIFT, "Diagnostic copy changed")
        build = common + ["-quiet", "-project", "MyFitPlate.xcodeproj", "-scheme", "MyFitPlate",
                          "-configuration", "Debug", "-derivedDataPath", dd,
                          "-disableAutomaticPackageResolution", "-onlyUsePackageVersionsFromResolvedFile",
                          "-skipPackageUpdates", "CODE_SIGN_IDENTITY=-", "DEVELOPMENT_TEAM=",
                          "ENABLE_CRASHLYTICS_UPLOAD=NO", "COMPILER_INDEX_STORE_ENABLE=NO",
                          "MYFITPLATE_EMULATOR_TESTS=NO", "ONLY_ACTIVE_ARCH=YES",
                          "OTHER_SWIFT_FLAGS=$(inherited) -j1", "build-for-testing",
                          "-only-testing:MyFitPlateUITests"]
        meta["buildExit"] = sp.run(build, cwd=src).returncode
        save(evidence / (source + "-build.json"), meta)
        require(meta["buildExit"] == 0, "Build failed for " + source)
        require(digest(src / LOCK) == LOCK_SHA, "Release lock changed during build")
        descriptor = verify_host(dd / "Build/Products")
        for row in ledger:
            if row["source"] != source:
                continue
            dest = evidence / ("%02d" % row["trial"])
            dest.mkdir()
            bundle = dest / "Test.xcresult"
            print(source, dest.name, row["selector"], flush=True)
            row["result"] = "started"
            save(evidence / "trials.json", ledger)
            args = common + ["-xctestrun", descriptor, "test-without-building",
                             "-only-testing:" + row["selector"], "-collect-test-diagnostics", "on-failure",
                             "-resultBundlePath", bundle]
            row["exit"] = sp.run(args, cwd=src).returncode
            row.update(result="unverified", evidenceErrors=[])
            save(evidence / "trials.json", ledger)
            try:
                collect(bundle, dest, row["selector"].split("/", 1)[1], row)
            except (RuntimeError, OSError, ValueError, KeyError, TypeError, sp.SubprocessError) as error:
                row["evidenceErrors"].append(str(error))
            save(evidence / "trials.json", ledger)
            print(json.dumps(row), flush=True)
    pairs = [paired(ledger[4], ledger[5]), paired(ledger[6], ledger[7])]
    save(evidence / "pairs.json", pairs)
    require(all(r["result"] == "passed" and not r["evidenceErrors"] for r in ledger)
            and pairs == ["matched", "matched"], "Review trials.json and pairs.json")


if __name__ == "__main__":
    main()
