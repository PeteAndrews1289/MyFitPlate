"""Separate synthetic observations for one reviewed release candidate. No assertion retries."""
import hashlib
import json
import os
import platform
import plistlib
import re
import shutil
import socket
import subprocess as sp
import sys
import time
from collections import Counter
from pathlib import Path

UNASSIGNED = "55acc7f3fd87722213b72c07d48cc777458bf4f9"
FIRST = "289b85786e134bcf54c0c4a4f50826e31bbdeb93"
BASE = "1732bda9de04667b49ded15c7ddfc7fbb326e4dd"
BASE_TREE = "f9df5f75a38f117ffbac7a81229b993037ebcd0b"
CANDIDATE = "a4d66e72a7e24681955a61bcd1d3d67c0ea8c26b"
TRACED = "ed839f44db1a1633a59cee729d99c56ed2aed9e5"
BRANCH = "codex/pr11-first-a4d66e72"
REPO = "PeteAndrews1289/MyFitPlate"
WRAPPER = {".github/workflows/pr11-first-execution.yml", "scripts/pr11_first_execution.py"}
CHANGES = {".github/workflows/ci.yml", "MyFitPlateUITests/Wave3CoachingUITests.swift"}
TRACE = {"CalorieBeta/Features/Workouts/ExerciseCardViews.swift", "MyFitPlateUITests/StrengthExperienceUITests.swift"}
LOCK = "MyFitPlate.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
LOCK_SHA = "63076f5b18ea17dcb69f5674b9be51b0c7f4efba9ce50ac200a5f297a1658489"
RECIPIENT = "0468e0b09a6078acd091431a941cfca5dd98637b421fedacb6096c40788ffa38900d61a5a1142a2e37cdfec773428eeeb58679565edbb9edb1b4f29f4a2f58f98d"
PLAN = (
    "BuffetUITests/testFavoriteSushiRoundReviewRepeatAndUndo",
    "BuffetUITests/testSharedKBBQLogsOnlyMyCookedShare",
    "MyFitPlateUITests/testManualFoodEditorSupportsDarkLargestAccessibilityText",
    "MyFitPlateUITests/testMealPlanningSupportFamilyUsesUnifiedHierarchy",
    "MyFitPlateUITests/testMyFoodsLibrarySupportsDarkLargestAccessibilityText",
    "PlannerWorkflowUITests/testDayOpensOnMealsAndLogsTheShownPortionOnce",
    "StrengthExperienceUITests/testReviewedTargetEditsSurviveLighterSuggestionAndCanBeReset",
    "Wave3CoachingUITests/testHomeMealOverridesPreviouslyBrowsedWeekWithoutChangingTheMeal",
    "WaveFourDailyTasksUITests/testTechniqueStepsOpenOfflineAndReturnWithoutChangingTheSet",
    "WaveFourWorkoutUITests/testEarlyNextSetGetsItsOwnRestAndReopeningEarlierSetKeepsThatRest",
    "WaveOneStrengthLoggingUITests/testLargestTextKeyboardCommandsRemainReachableWithoutLoggingOnNext",
    "WaveTwoStrengthDepthUITests/testLargestTextWholeSessionTargetsApplyAndUndoWithoutCompletingSets",
)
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
    # CoreSimulator may need more than a minute to enumerate runtimes on a fresh hosted VM.
    discovery = args[:3] == ("xcrun", "simctl", "list")
    return sp.check_output(args, text=True, timeout=600 if discovery else 60).strip()


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            sha.update(block)
    return sha.hexdigest()


def verify_event(env, event):
    require(env["GITHUB_REPOSITORY"] == REPO and env["GITHUB_EVENT_NAME"] == "push"
            and env["GITHUB_REF"] == event["ref"] == "refs/heads/" + BRANCH
            and event["created"] is False
            and event["before"] == UNASSIGNED
            and event["deleted"] is False and event["forced"] is False
            and env["GITHUB_SHA"] == event["after"], "Unexpected event or attempt")


def prior_attempts(env):
    # No automatic rerun. Refuse to repeat even setup if a prior attempt acquired a runner.
    run, attempt = int(env["GITHUB_RUN_ID"]), int(env["GITHUB_RUN_ATTEMPT"])
    require(run > 0 and attempt >= 1, "Invalid invocation")
    for n in range(1, attempt):
        url = f"https://api.github.com/repos/{REPO}/actions/runs/{run}/attempts/{n}/jobs"
        data = json.loads(output("/usr/bin/curl", "-qfsS", "--max-time", "30", url))
        require(data["total_count"] == 1, "Unexpected job inventory")
        job, = data["jobs"]
        require(job["head_sha"] == env["GITHUB_SHA"] and job["run_id"] == run and job["run_attempt"] == n
                and job["status"] == "completed" and job["conclusion"] == "cancelled"
                and job["runner_id"] == 0 and not job["runner_name"] and job["steps"] == [],
                "Prior attempt was not an unassigned cancellation")


def revision(tmp, head):
    require(output("git", "rev-parse", "HEAD") == head
            and output("git", "log", "-1", "--format=%P") == UNASSIGNED
            and output("git", "log", "-1", "--format=%P", UNASSIGNED) == FIRST
            and output("git", "log", "-1", "--format=%P", FIRST) == BASE
            and set(output("git", "diff", "--no-renames", "--name-only", UNASSIGNED, head).splitlines()) == WRAPPER
            and output("git", "rev-parse", BASE + "^{tree}") == BASE_TREE, "Wrong source commit")
    require(not output("git", "status", "--porcelain", "--untracked-files=no"), "Dirty source")
    paths = set(output("git", "diff", "--no-renames", "--name-only", BASE, head).splitlines())
    traced = paths == WRAPPER | CHANGES | TRACE
    require(traced or paths == WRAPPER | CHANGES, "Unexpected files")
    # Reconstruct the release tree without the two files added by this diagnostic.
    env = dict(os.environ, GIT_INDEX_FILE=str(tmp / "review-index"))
    sp.run(["git", "read-tree", BASE], env=env, check=True)
    for name in sorted(paths - WRAPPER):
        mode, kind, oid = output("git", "ls-tree", head, "--", name).split("\t")[0].split()
        require(mode == "100644" and kind == "blob", "Unexpected entry")
        sp.run(["git", "update-index", "--add", "--cacheinfo", mode, oid, name], env=env, check=True)
    actual = sp.check_output(["git", "write-tree"], text=True, env=env).strip()
    require(actual == (TRACED if traced else CANDIDATE), "Unreviewed tree")
    return actual


def stage(src):
    roots = {"CalorieBeta", "CalorieWidget", "LiveActivity", "MyFitPlate.xcodeproj", "MyFitPlateCore",
             "MyFitPlateDesign", "MyFitPlateTests", "MyFitPlateUITests", "MyFitPlateWatch Watch App",
             "MyFitPlate.xctestplan", ".swiftlint.yml", ".swiftlint-baseline.json"}
    for name in output("git", "ls-files", "-z").rstrip("\0").split("\0"):
        file = Path(name)
        if (file.parts[0] not in roots and file.suffix != ".entitlements"
                and name not in {"docs/privacy_policy.md", "docs/terms_of_service.md"}):
            continue
        if file.name.startswith("GoogleService-Info") or file.suffix == ".xcconfig":
            continue
        require(file.resolve() == Path.cwd() / file and file.is_file(), "Unsafe build input")
        dest = src / file
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(file, dest)
    (src / "secrets.xcconfig").write_text("".join(k + " =\n" for k in PROVIDERS))
    (src / "CalorieBeta/GoogleService-Info.plist").write_bytes(plistlib.dumps(DEMO))
    info = src / "CalorieBeta/Info.plist"
    info.write_bytes(plistlib.dumps({**plistlib.loads(info.read_bytes()), **FLAGS}))
    require(digest(src / LOCK) == LOCK_SHA, "Package lock drift")


def loopback():
    for key, port in (("FIRESTORE_EMULATOR_HOST", 8080), ("FIREBASE_AUTH_EMULATOR_HOST", 9099)):
        require(os.environ[key] == f"127.0.0.1:{port}", "Wrong endpoint")
        hosts = output("/usr/sbin/lsof", "-nP", f"-iTCP:{port}", "-sTCP:LISTEN", "-Fn").splitlines()
        require([h for h in hosts if h.startswith("n")] == [f"n127.0.0.1:{port}"], "Unsafe listener")
        with socket.create_connection(("127.0.0.1", port), timeout=4) as connection:
            connection.sendall(b"GET / HTTP/1.0\r\nHost: 127.0.0.1\r\n\r\n")
            require(b" 200 " in connection.recv(128), "Emulator did not answer")


def smoke(tmp, evidence):
    backend = tmp / "emulators"
    backend.mkdir()
    for name in ("firebase.json", "firestore.rules", "firestore.indexes.json"):
        shutil.copyfile(name, backend / name)
    shutil.copyfile(__file__, backend / "probe.py")
    home = backend / "home"
    home.mkdir()
    env = dict(os.environ, HOME=str(home), FIREBASE_CLI_DISABLE_USAGE="1", NO_UPDATE_NOTIFIER="1")
    java = output("java", "--version")
    node = output("node", "--version")
    cli = ["npx", "--yes", "firebase-tools@" + env["FIREBASE_CLI_VERSION"]]
    version = sp.check_output(cli + ["--version"], cwd=backend, env=env, text=True, timeout=180).strip()
    save(evidence / "versions.json", dict(java=java, node=node, firebase=version))
    require(env["FIREBASE_JAVA_VERSION"] == "25" and java.startswith("openjdk 25") and "Temurin" in java
            and node.startswith("v22.") and version == env["FIREBASE_CLI_VERSION"] == "16.0.0", "Tool drift")
    sp.run(cli + ["emulators:exec", "--project", "myfitplate-test-project", "--only", "firestore,auth",
                  "python3 -IB probe.py loopback"], env=env, cwd=backend, check=True, timeout=240)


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
    started = time.monotonic()
    try:
        runtimes = json.loads(output("xcrun", "simctl", "list", "runtimes", "-j"))["runtimes"]
    finally:
        report["runtime_list_seconds"] = round(time.monotonic() - started, 3)
        save(evidence / "host.json", report)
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
    require(not ui[0].get("SkipTestIdentifiers") and not ui[0].get("OnlyTestIdentifiers"),
            "Unexpected selector override")
    require(all(t.get(key, {}).get("MYFITPLATE_EMULATOR_TESTS", "NO") in ("NO", "")
                for t in groups[0]["TestTargets"]
                for key in ("EnvironmentVariables", "TestingEnvironmentVariables", "UITargetAppEnvironmentVariables")),
            "Unexpected emulator opt-in")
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


def verify_inventory(inventory):
    canonical = "".join(sorted(f"{case}()\n" for case in inventory))
    require(len(inventory) == 380 and set(PLAN) <= inventory and hashlib.sha256(canonical.encode()).hexdigest()
            == "1e8bde2fdc471e3a8a5bb9dfd3c72daf587a4fc531865296d62702091393e2da", "Wrong compiled inventory")


def first_starts(log):
    return re.findall(r"Test Case '-\[MyFitPlateUITests\.(\w+) (test\w+)\]' started\.", log)


def partial(log, code):
    starts = [f"{c}/{m}" for c, m in first_starts(log)]
    results = re.findall(r"Test Case '-\[MyFitPlateUITests\.(\w+) (test\w+)\]' (passed|failed|skipped)", log)
    observed = {case: ("unknown" if case in starts else "unstarted") for case in PLAN}
    for c, m, outcome in results:
        observed[f"{c}/{m}"] = outcome
    return dict(exit=code, starts=starts, terminal=results, observed=observed, reconciled=False)


def reconcile(summary, tests, log, exit_code):
    actual = list(cases(tests))
    expected = Counter(PLAN)
    starts = first_starts(log)
    counts = Counter(result for _, result in actual)
    exact = (len(expected) == len(PLAN) == 12 and Counter(f"{c}/{m}" for c, m in starts) == expected
             and Counter(name for name, _ in actual) == Counter(case + "()" for case in PLAN)
             and summary["totalTestCount"] == len(PLAN))
    devices = [item["device"] for item in summary["devicesAndConfigurations"]]
    host = [(d["modelName"], d["osVersion"], d["osBuildNumber"], d["architecture"]) for d in devices]
    ok = (exact and host == [("iPhone 16", "26.2", "23C54", "arm64")] and exit_code == 0
          and counts == {"Passed": len(PLAN)} and summary["result"] == "Passed"
          and summary["passedTests"] == len(PLAN)
          and all(summary[k] == 0 for k in ("failedTests", "skippedTests", "expectedFailures")))
    return dict(exact=exact, starts=starts, results=actual, counts=dict(counts), exit=exit_code, ok=ok)


def collect_trace(device, evidence, started):
    container = Path(output("xcrun", "simctl", "get_app_container", device, DEMO["BUNDLE_ID"], "data"))
    require(device in container.parts and "Data" in container.parts, "Unexpected app container")
    found = []
    for f in (container / "tmp").glob("pr11-3Qf6acb6-D1-*.json"):
        require(not f.is_symlink() and started <= f.stat().st_mtime and f.stat().st_size < 100_000,
                "Stale or invalid trace")
        events = json.loads(f.read_bytes())
        require(len(events) == int(f.stem.split("-")[-1]), "Malformed trace")
        found.append(events)
    require(found, "Missing trace")
    save(evidence / "picker.json", max(found, key=len))


def observe(tmp, evidence, source):
    smoke(tmp, evidence)
    report = dict(tree=source)
    device = select_host(report, evidence)
    src, dd = tmp / "synthetic", tmp / "pr11-dd"
    src.mkdir()
    stage(src)
    require(shutil.disk_usage(tmp).free >= 18 * 2**30, "Insufficient build space")
    common = ["xcodebuild", "-destination", "platform=iOS Simulator,id=" + device,
              "-jobs", "1", "-parallel-testing-enabled", "NO",
              "-maximum-concurrent-test-simulator-destinations", "1"]
    args = common + ["-quiet", "-project", "MyFitPlate.xcodeproj", "-scheme", "MyFitPlate",
                     "-configuration", "Debug", "-derivedDataPath", dd,
                     "-disableAutomaticPackageResolution", "-onlyUsePackageVersionsFromResolvedFile",
                     "-skipPackageUpdates", "CODE_SIGN_IDENTITY=-", "DEVELOPMENT_TEAM=",
                     "ENABLE_CRASHLYTICS_UPLOAD=NO", "COMPILER_INDEX_STORE_ENABLE=NO",
                     "MYFITPLATE_EMULATOR_TESTS=NO", "ONLY_ACTIVE_ARCH=YES",
                     "OTHER_SWIFT_FLAGS=$(inherited) -j1", "build-for-testing",
                     "-only-testing:MyFitPlateUITests"]
    sp.run(args, cwd=src, timeout=3600, check=True)
    require(digest(src / LOCK) == LOCK_SHA, "Build changed package lock")
    products = dd / "Build/Products"
    descriptor = verify_host(products)
    runner = products / "Debug-iphonesimulator/MyFitPlateUITests-Runner.app"
    binary = runner / "PlugIns/MyFitPlateUITests.xctest/MyFitPlateUITests"
    symbols = sp.check_output(["xcrun", "nm", "-arch", "arm64", "-U", "-j", binary])
    demangled = sp.check_output(["xcrun", "swift-demangle", "--compact"], input=symbols).decode()
    inventory = {f"{c}/{m}" for c, m in re.findall(r"^@objc MyFitPlateUITests\.(\w+)\.(test\w+)\(\)",
                                                  demangled, re.M)}
    verify_inventory(inventory)
    save(evidence / "compiled.json", sorted(inventory))
    require(shutil.disk_usage(tmp).free >= 8 * 2**30, "Insufficient result space")
    bundle = evidence / "First.xcresult"
    log = evidence / "first.txt"
    started = time.time()
    save(evidence / "planned.json", dict(cases=PLAN, started=started))
    args = common + ["-xctestrun", descriptor, "test-without-building",
                     "-collect-test-diagnostics", "on-failure", "-resultBundlePath", bundle]
    args += ["-only-testing:MyFitPlateUITests/" + case for case in PLAN]
    with log.open("xb") as stream:
        try:
            status = sp.run(args, cwd=src, stdout=stream, stderr=sp.STDOUT, timeout=2100).returncode
        except sp.TimeoutExpired:
            status = 124
    save(evidence / "exit.json", status)
    raw = log.read_text(errors="replace")
    save(evidence / "provisional.json", partial(raw, status))
    if source == TRACED:
        try:
            collect_trace(device, evidence, started)
        except Exception as exc:
            save(evidence / "trace-error.json", str(exc))
    if status:
        try:
            sp.run(["xcrun", "simctl", "io", device, "screenshot", evidence / "end.png"], timeout=20)
        except sp.TimeoutExpired:
            pass
    tool = ["xcrun", "xcresulttool"]
    for part in ("summary", "tests"):
        with (evidence / (part + ".json")).open("xb") as stream:
            sp.run(tool + ["get", "test-results", part, "--path", bundle], stdout=stream, check=True)
    summary = json.loads((evidence / "summary.json").read_bytes())
    tests = json.loads((evidence / "tests.json").read_bytes())
    ledger = reconcile(summary, tests, raw, status)
    save(evidence / "ledger.json", ledger)
    # Keep the original bundle, including XCTest screenshots and on-failure screen recordings.
    attachments = tmp / "review"
    sp.run(tool + ["export", "attachments", "--path", bundle, "--output-path", attachments], check=True)
    manifest = json.loads((attachments / "manifest.json").read_bytes())
    save(evidence / "attachments.json", manifest)
    items = [a for case in manifest for a in case["attachments"]]
    files = [attachments / a["exportedFileName"] for a in items]
    require(all(f.resolve().parent == attachments.resolve() and f.is_file() and f.stat().st_size for f in files),
            "Invalid media attachment")
    require(any(f.suffix.lower() in (".png", ".jpg", ".jpeg", ".heic") for f in files), "Missing screenshots")
    for name, result in ledger["results"]:
        if result == "Failed":
            require(any(case["testIdentifier"].split("/")[-2:] == name.split("/") and
                        any(a["exportedFileName"].lower().endswith((".mp4", ".mov")) for a in case["attachments"])
                        for case in manifest), "Missing failure recording")
    require(source != TRACED or (evidence / "picker.json").exists(), "Trace unavailable")
    require(ledger["ok"], "First execution failed or inventory mismatch")


def seal(tmp, evidence):
    require(evidence.resolve() == evidence and evidence.is_dir() and not any(f.is_symlink() for f in evidence.rglob("*")),
            "Unverified evidence")
    total = sum(f.stat().st_size for f in evidence.rglob("*") if f.is_file())
    require(0 < total < 4 * 2**30 and shutil.disk_usage(tmp).free >= total + 2**30, "Evidence budget exceeded")
    dest = tmp / "pr11.aea"
    require(not dest.exists() and not dest.is_symlink(), "Output collision")
    sp.run(["/usr/bin/aa", "archive", "-t", "2", "-d", evidence, "-o", dest,
            "-recipient-pub-value", "hex:" + RECIPIENT], check=True, timeout=300,
           stdout=sp.DEVNULL, stderr=sp.DEVNULL)
    with dest.open("rb") as handle:
        require(handle.read(8) == b"AEA1\x03\x00\x00\x00", "Not an ECDHE Apple Encrypted Archive")
    print("Encrypted archive SHA-256", digest(dest))


def main():
    os.umask(0o077)
    action, = sys.argv[1:]
    if action == "loopback":
        require(os.environ["GCLOUD_PROJECT"] == "myfitplate-test-project", "Wrong emulator project")
        loopback()
        return
    verify_event(os.environ, json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_bytes()))
    if action == "verify":
        prior_attempts(os.environ)
    tmp = Path(os.environ["RUNNER_TEMP"]).resolve()
    head = os.environ["GITHUB_SHA"]
    evidence = tmp / "pr11-private"
    run_id = os.environ["GITHUB_RUN_ID"]
    keep = {"PATH", "HOME", "LANG", "USER", "LOGNAME", "TMPDIR", "SHELL", "CI", "JAVA_HOME",
            "FIREBASE_CLI_VERSION", "FIREBASE_JAVA_VERSION"}
    for key in list(os.environ):
        if key not in keep:
            del os.environ[key]
    os.environ["MYFITPLATE_EMULATOR_TESTS"] = "NO"
    if action == "verify":
        require(os.uname().sysname == "Darwin", "macOS only")
        actual = revision(tmp, head)
        evidence.mkdir()
        save(evidence / "source.json", dict(parent=UNASSIGNED, release=BASE, candidate=CANDIDATE, source=actual, head=head, run=run_id))
        print("Verified source", actual)
    elif action == "observe":
        actual = revision(tmp, head)
        require(actual == json.loads((evidence / "source.json").read_bytes())["source"], "Changed tree")
        observe(tmp, evidence, actual)
    elif action == "seal":
        session = tmp / "pr11-session.txt"
        if session.is_file() and not session.is_symlink():
            shutil.copyfile(session, evidence / "session.txt")
        seal(tmp, evidence)
    else:
        raise RuntimeError("Unknown operation")


if __name__ == "__main__":
    try:
        main()
    except Exception:
        if sys.argv[1:] in (["verify"], ["seal"]):
            sys.exit("Source or encrypted evidence validation failed.")
        raise
