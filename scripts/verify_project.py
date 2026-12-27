#!/usr/bin/env python3
"""Static verification script for UniversalTVRemote (iOS 16+ / Swift 5.9).

Checks:
  a) Balanced delimiters ({}, (), []), string quotes (including multiline,
     raw strings, and string interpolation), and nested block comments across
     all `.swift` files.
  b) Zero forbidden iOS 17-only APIs in non-comment Swift code.
  c) Heuristic force-unwrap (`!`, `try!`, `as!`) detection in non-test code.
  d) Validity of Info.plist (XML + plistlib), Assets.xcassets JSON files,
     and YAML files (project.yml, .github/workflows/ios-build.yml).
  e) Cross-file Swift symbol existence checks for core architecture types and
     referenced project symbols.
  f) Crisp summary report with file counts and line counts.
"""

from __future__ import annotations

import argparse
import json
import os
import plistlib
import re
import sys
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, List, Optional, Set, Tuple

try:
    import yaml  # type: ignore
    HAS_PYYAML = True
except ImportError:
    HAS_PYYAML = False


FORBIDDEN_IOS17_PATTERNS: List[Tuple[str, re.Pattern[str]]] = [
    ("@Observable macro (use ObservableObject)", re.compile(r"@Observable\b")),
    ("ContentUnavailableView (iOS 17+)", re.compile(r"\bContentUnavailableView\b")),
    (".sensoryFeedback (iOS 17+)", re.compile(r"\.sensoryFeedback\b")),
    ("#Preview macro (Xcode 15 / iOS 17+; use PreviewProvider)", re.compile(r"#Preview\b")),
    (".containerRelativeFrame (iOS 17+)", re.compile(r"\.containerRelativeFrame\b")),
    (".symbolEffect (iOS 17+)", re.compile(r"\.symbolEffect\b")),
]

EXPECTED_CORE_SYMBOLS: List[str] = [
    # Foundation / Coordinator
    "TVPlatform",
    "TVCapabilities",
    "TVDevice",
    "TVConnectionState",
    "TVKeyDirection",
    "TVRemoteCommand",
    "TVVolumeState",
    "TVTextFieldState",
    "TVAppShortcut",
    "TVClientEvent",
    "TVDeviceError",
    "RemotePreferences",
    "TVCredentials",
    "TVProtocolClient",
    "TVDiscoveryProviding",
    "TVStorageProviding",
    "HapticProviding",
    "WakeOnLANProviding",
    "TVClientFactoring",
    "TVInputValidator",
    "RemoteTheme",
    "TactileButtonStyle",
    "RemoteCardModifier",
    # Discovery & Network
    "SSDPDiscoveryService",
    "MDNSDiscoveryService",
    "TVDiscoveryCoordinator",
    "WakeOnLANService",
    "ManualIPProbeService",
    # Samsung
    "SamsungKeyMap",
    "SamsungDeviceInfoParser",
    "SamsungTrustDelegate",
    "SamsungWebSocketClient",
    # Android TV Codec / Crypto / Client
    "ProtobufWriter",
    "ProtobufReader",
    "ProtobufWireValue",
    "ProtobufFrameDecoder",
    "AndroidTVMessages",
    "AndroidTVKeyMap",
    "ASN1DERBuilder",
    "ClientIdentityManager",
    "AndroidTVCertParser",
    "AndroidTVTLSConnection",
    "AndroidTVPairingClient",
    "AndroidTVRemoteClient",
    # Storage / Haptics / Session
    "KeychainStore",
    "DeviceRepository",
    "HapticManager",
    "DemoTVClient",
    "TVSessionManager",
    # Views / ViewModels / App
    "RemoteViewModel",
    "RemoteMainView",
    "TopControlBarView",
    "DPadView",
    "VolumeChannelRockersView",
    "PlaybackStripView",
    "QuickActionGridView",
    "TrackpadView",
    "NumpadView",
    "AppCatalog",
    "AppsLauncherView",
    "TVKeyboardSheet",
    "ColorKeysBar",
    "AppContainer",
    "RootTabView",
    "UniversalTVRemoteApp",
    "DeviceListViewModel",
    "DeviceListView",
    "ManualAddTVSheet",
    "PairingSheetView",
    "SettingsView",
    "LocalNetworkGuideView",
]

SYMBOL_DECL_RE = re.compile(
    r"\b(?:class|struct|enum|protocol|actor|typealias)\s+([A-Za-z_][A-Za-z0-9_]*)\b"
)

PROJECT_PREFIXES = (
    "TV",
    "Remote",
    "Samsung",
    "AndroidTV",
    "Protobuf",
    "ASN1",
    "ClientIdentity",
    "WakeOnLAN",
    "SSDP",
    "MDNS",
    "ManualIP",
    "ManualAdd",
    "Keychain",
    "Device",
    "Haptic",
    "DemoTV",
    "TopControl",
    "DPad",
    "VolumeChannel",
    "PlaybackStrip",
    "QuickAction",
    "Trackpad",
    "Numpad",
    "AppCatalog",
    "AppsLauncher",
    "ColorKeys",
    "AppContainer",
    "RootTab",
    "UniversalTVRemote",
    "PairingSheet",
    "SettingsView",
    "LocalNetworkGuide",
)

# Standard Apple/Swift symbols starting with one of the prefixes above
IGNORED_EXTERNAL_SYMBOLS: Set[str] = {
    "DeviceOrientation",
    "Settings",
}


@dataclass
class Issue:
    severity: str  # "ERROR" | "WARN"
    category: str
    path: Path
    line: Optional[int]
    message: str

    def format(self, root: Path) -> str:
        rel = self.path
        try:
            rel = self.path.relative_to(root)
        except ValueError:
            pass
        loc = f"{rel}:{self.line}" if self.line is not None else str(rel)
        return f"[{self.severity}] ({self.category}) {loc}: {self.message}"


@dataclass
class SwiftScanResult:
    stripped_code: str
    issues: List[Issue] = field(default_factory=list)


def scan_swift_file(path: Path, text: str) -> SwiftScanResult:
    """Lex Swift source to strip comments/strings and verify balanced delimiters & quotes."""
    issues: List[Issue] = []
    n = len(text)
    i = 0
    line = 1

    # Stack of active states:
    # ("delim", ch, line) for '{', '(', '['
    # ("interp", hash_count, is_multiline, open_line) for string interpolation \( or \#(
    stack: List[Tuple[str, ...]] = []
    code_chars: List[str] = []

    matching_close = {"{": "}", "(": ")", "[": "]"}
    matching_open = {"}": "{", ")": "(", "]": "["}

    def consume_string(start_idx: int, start_line: int, hashes: int, multiline: bool) -> Tuple[int, int, bool]:
        """Consume from right after the opening quote(s) until closing quote(s) or interpolation.

        Returns (next_index, next_line, hit_interpolation).
        """
        idx = start_idx
        cur_line = start_line
        quote_delim = ('"""' if multiline else '"') + ("#" * hashes)
        interp_prefix = "\\" + ("#" * hashes) + "("
        escape_prefix = "\\" + ("#" * hashes)

        while idx < n:
            ch = text[idx]

            # Check interpolation start: \( or \#(
            if text.startswith(interp_prefix, idx):
                code_chars.append(" ")
                return idx + len(interp_prefix), cur_line, True

            # Check escape sequence: \X or \#X
            if text.startswith(escape_prefix, idx):
                idx += len(escape_prefix)
                if idx < n:
                    if text[idx] == "\n":
                        cur_line += 1
                        code_chars.append("\n")
                    idx += 1
                continue

            # Check closing delimiter
            if text.startswith(quote_delim, idx):
                # For multiline strings, make sure 4+ consecutive quotes still match cleanly at the end
                if multiline and idx + len(quote_delim) < n and hashes == 0 and text[idx + 3] == '"':
                    idx += 1
                    continue
                return idx + len(quote_delim), cur_line, False

            if not multiline and ch == "\n":
                issues.append(
                    Issue("ERROR", "syntax", path, start_line, "Unclosed single-line string literal.")
                )
                code_chars.append("\n")
                return idx + 1, cur_line + 1, False

            if ch == "\n":
                cur_line += 1
                code_chars.append("\n")
            idx += 1

        issues.append(
            Issue(
                "ERROR",
                "syntax",
                path,
                start_line,
                f"Unclosed {'multiline ' if multiline else ''}string literal (hashes={hashes}).",
            )
        )
        return n, cur_line, False

    while i < n:
        ch = text[i]

        # Line comment
        if ch == "/" and i + 1 < n and text[i + 1] == "/":
            i += 2
            while i < n and text[i] != "\n":
                i += 1
            continue

        # Nested block comment /* ... */
        if ch == "/" and i + 1 < n and text[i + 1] == "*":
            comment_start_line = line
            depth = 1
            i += 2
            while i < n and depth > 0:
                if text[i] == "/" and i + 1 < n and text[i + 1] == "*":
                    depth += 1
                    i += 2
                elif text[i] == "*" and i + 1 < n and text[i + 1] == "/":
                    depth -= 1
                    i += 2
                else:
                    if text[i] == "\n":
                        line += 1
                        code_chars.append("\n")
                    i += 1
            if depth != 0:
                issues.append(
                    Issue("ERROR", "syntax", path, comment_start_line, "Unclosed block comment '/*'.")
                )
            code_chars.append(" ")
            continue

        # Raw string literal: #"..."# or #"""..."""#
        if ch == "#":
            j = i
            while j < n and text[j] == "#":
                j += 1
            hashes = j - i
            if j < n and text[j] == '"':
                is_multi = text.startswith('"""', j)
                open_line = line
                after_open = j + (3 if is_multi else 1)
                # Emit placeholder token so force-unwrap heuristic sees a literal, not an identifier
                code_chars.append('""')
                i, line, hit_interp = consume_string(after_open, open_line, hashes, is_multi)
                if hit_interp:
                    stack.append(("interp", str(hashes), "1" if is_multi else "0", str(open_line)))
                continue

        # Regular or multiline string literal
        if ch == '"':
            is_multi = text.startswith('"""', i)
            open_line = line
            after_open = i + (3 if is_multi else 1)
            code_chars.append('""')
            i, line, hit_interp = consume_string(after_open, open_line, 0, is_multi)
            if hit_interp:
                stack.append(("interp", "0", "1" if is_multi else "0", str(open_line)))
            continue

        # Delimiters
        if ch in matching_close:
            stack.append(("delim", ch, str(line)))
            code_chars.append(ch)
            i += 1
            continue

        if ch in matching_open:
            expected_open = matching_open[ch]
            if ch == ")" and stack and stack[-1][0] == "interp":
                _, h_str, m_str, open_line_str = stack.pop()
                code_chars.append(" ")
                i, line, hit_interp = consume_string(i + 1, line, int(h_str), m_str == "1")
                if hit_interp:
                    stack.append(("interp", h_str, m_str, open_line_str))
                continue

            if not stack or stack[-1][0] != "delim" or stack[-1][1] != expected_open:
                found_desc = "end of stack"
                if stack:
                    if stack[-1][0] == "delim":
                        found_desc = f"'{stack[-1][1]}' opened at line {stack[-1][2]}"
                    else:
                        found_desc = f"string interpolation opened at line {stack[-1][3]}"
                issues.append(
                    Issue("ERROR", "syntax", path, line, f"Unmatched '{ch}' (top of stack: {found_desc}).")
                )
            else:
                stack.pop()
            code_chars.append(ch)
            i += 1
            continue

        if ch == "\n":
            line += 1
        code_chars.append(ch)
        i += 1

    while stack:
        entry = stack.pop()
        if entry[0] == "delim":
            issues.append(
                Issue("ERROR", "syntax", path, int(entry[2]), f"Unclosed '{entry[1]}'.")
            )
        else:
            issues.append(
                Issue("ERROR", "syntax", path, int(entry[3]), "Unclosed string interpolation '\\('.")
            )

    return SwiftScanResult(stripped_code="".join(code_chars), issues=issues)


def check_forbidden_ios17(path: Path, stripped_code: str) -> List[Issue]:
    issues: List[Issue] = []
    for line_no, line in enumerate(stripped_code.splitlines(), start=1):
        for label, pattern in FORBIDDEN_IOS17_PATTERNS:
            if pattern.search(line):
                issues.append(
                    Issue("ERROR", "ios16-compat", path, line_no, f"Forbidden iOS 17+ API: {label}")
                )
    return issues


def check_force_unwraps(path: Path, stripped_code: str) -> List[Issue]:
    """Heuristically flag `try!`, `as!`, IUOs, and postfix force unwraps (`expr!`)."""
    issues: List[Issue] = []
    force_kw_re = re.compile(r"\b(?:try|as)!")
    # Postfix '!' immediately after an identifier char, ')', ']', or '"',
    # not followed by '=' (excludes '!=', '!==').
    postfix_re = re.compile(r'(?<=[A-Za-z0-9_)\]])!(?!=)')
    # Exclude Swift preprocessor directives or `self!` etc.; also filter `init!` separately (still flagged)
    for line_no, line in enumerate(stripped_code.splitlines(), start=1):
        stripped = line.strip()
        if stripped.startswith("#if") or stripped.startswith("#elseif"):
            continue

        matched_positions: Set[int] = set()
        for m in force_kw_re.finditer(line):
            matched_positions.add(m.end() - 1)
            issues.append(
                Issue("WARN", "force-unwrap", path, line_no, f"Force keyword '{m.group(0)}' found: {stripped}")
            )

        for m in postfix_re.finditer(line):
            pos = m.start()
            if pos in matched_positions:
                continue
            # Ignore `try!` / `as!` already handled and skip `!=` (already excluded by lookahead)
            # Check `before` character wasn't part of a binary operator word like `return!flag`
            before_word = re.search(r"([A-Za-z_][A-Za-z0-9_]*)$", line[:pos])
            if before_word and before_word.group(1) in {
                "return", "guard", "if", "while", "where", "case", "in", "throws", "rethrows",
                "else", "let", "var", "throw", "await", "yield",
            }:
                continue
            # Ignore `!=` or `!==` or double `!!` handled once
            issues.append(
                Issue("WARN", "force-unwrap", path, line_no, f"Potential force unwrap '!' found: {stripped}")
            )
    return issues


def validate_plist(path: Path) -> List[Issue]:
    issues: List[Issue] = []
    raw = path.read_bytes()
    try:
        ET.fromstring(raw)
    except ET.ParseError as exc:
        issues.append(Issue("ERROR", "xml", path, None, f"Invalid XML: {exc}"))
        return issues

    try:
        parsed = plistlib.loads(raw)
        if not isinstance(parsed, dict):
            issues.append(Issue("ERROR", "plist", path, None, "Info.plist root element must be a dictionary."))
    except Exception as exc:
        issues.append(Issue("ERROR", "plist", path, None, f"Invalid plist format: {exc}"))
    return issues


def validate_json(path: Path) -> List[Issue]:
    issues: List[Issue] = []
    try:
        json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        issues.append(Issue("ERROR", "json", path, None, f"Invalid JSON: {exc}"))
    return issues


def validate_yaml(path: Path) -> List[Issue]:
    issues: List[Issue] = []
    text = path.read_text(encoding="utf-8")

    if HAS_PYYAML:
        try:
            doc = yaml.safe_load(text)
            if doc is None:
                issues.append(Issue("ERROR", "yaml", path, None, "YAML document is empty."))
        except Exception as exc:
            issues.append(Issue("ERROR", "yaml", path, None, f"Invalid YAML: {exc}"))
        return issues

    # Fallback lightweight YAML validator when PyYAML is not installed.
    has_mapping = False
    for line_no, raw_line in enumerate(text.splitlines(), start=1):
        if "\t" in raw_line:
            issues.append(Issue("ERROR", "yaml", path, line_no, "Tab indentation is forbidden in YAML."))
        stripped = raw_line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if stripped == "---" or stripped == "...":
            continue
        indent = len(raw_line) - len(raw_line.lstrip(" "))
        if indent % 2 != 0:
            issues.append(
                Issue("WARN", "yaml", path, line_no, f"Odd indentation ({indent} spaces); verify YAML alignment.")
            )
        # Accept list items, mapping keys, or continuation scalars
        if stripped.startswith("- "):
            has_mapping = True
            continue
        if ":" in stripped:
            has_mapping = True
            continue
    if not has_mapping:
        issues.append(Issue("ERROR", "yaml", path, None, "YAML file contains no mappings or list items."))
    return issues


def is_test_file(path: Path, root: Path) -> bool:
    try:
        parts = path.relative_to(root).parts
    except ValueError:
        parts = path.parts
    return "Tests" in parts or path.name.endswith("Tests.swift")


def is_ignored_path(path: Path, root: Path) -> bool:
    try:
        parts = path.relative_to(root).parts
    except ValueError:
        parts = path.parts
    return any(p in {".build", ".git", "DerivedData", "__pycache__"} for p in parts)


def run_verification(root: Path, fail_on_force_unwrap: bool = False) -> int:
    if not root.exists():
        print(f"ERROR: Root directory does not exist: {root}", file=sys.stderr)
        return 2

    issues: List[Issue] = []

    swift_files = sorted(
        p for p in root.rglob("*.swift") if p.is_file() and not is_ignored_path(p, root)
    )
    app_swift_files = [p for p in swift_files if not is_test_file(p, root)]
    test_swift_files = [p for p in swift_files if is_test_file(p, root)]

    total_lines = 0
    app_lines = 0
    test_lines = 0
    declared_symbols: Dict[str, List[Path]] = {}
    app_stripped_by_file: Dict[Path, str] = {}

    for sf in swift_files:
        text = sf.read_text(encoding="utf-8")
        line_count = len(text.splitlines())
        total_lines += line_count
        if is_test_file(sf, root):
            test_lines += line_count
        else:
            app_lines += line_count

        scan = scan_swift_file(sf, text)
        issues.extend(scan.issues)
        issues.extend(check_forbidden_ios17(sf, scan.stripped_code))

        if not is_test_file(sf, root):
            app_stripped_by_file[sf] = scan.stripped_code
            fu_issues = check_force_unwraps(sf, scan.stripped_code)
            if fail_on_force_unwrap:
                for item in fu_issues:
                    item.severity = "ERROR"
            issues.extend(fu_issues)

        for sym in SYMBOL_DECL_RE.findall(scan.stripped_code):
            declared_symbols.setdefault(sym, []).append(sf)

    # Validate Info.plist
    plist_files = sorted(
        p for p in root.rglob("Info.plist") if p.is_file() and not is_ignored_path(p, root)
    )
    if not plist_files:
        issues.append(Issue("ERROR", "config", root / "UniversalTVRemote/Resources/Info.plist", None, "Info.plist not found."))
    for pf in plist_files:
        issues.extend(validate_plist(pf))

    # Validate Assets.xcassets/**/*.json
    json_files = sorted(
        p for p in root.rglob("*.json")
        if p.is_file() and not is_ignored_path(p, root) and "Assets.xcassets" in p.parts
    )
    if not json_files:
        issues.append(Issue("ERROR", "config", root / "UniversalTVRemote/Resources/Assets.xcassets", None, "No Assets.xcassets JSON files found."))
    for jf in json_files:
        issues.extend(validate_json(jf))

    # Validate YAML configs
    yaml_targets = [
        root / "project.yml",
        root / ".github" / "workflows" / "ios-build.yml",
    ]
    for yf in yaml_targets:
        if not yf.exists():
            issues.append(Issue("ERROR", "config", yf, None, f"Required YAML file missing: {yf.name}"))
        else:
            issues.extend(validate_yaml(yf))

    # Cross-file symbol checks: expected core symbols
    missing_core: List[str] = []
    for sym in EXPECTED_CORE_SYMBOLS:
        if sym not in declared_symbols:
            missing_core.append(sym)
            issues.append(
                Issue("ERROR", "symbols", root, None, f"Expected project symbol '{sym}' is not declared in any .swift file.")
            )

    # Cross-file symbol checks: referenced project-prefixed types in app files
    ident_re = re.compile(r"\b([A-Z][A-Za-z0-9_]+)\b")
    missing_refs: Set[Tuple[str, Path]] = set()
    for sf, stripped in app_stripped_by_file.items():
        # Skip Package.swift target names
        if sf.name == "Package.swift":
            continue
        for m in ident_re.finditer(stripped):
            name = m.group(1)
            if name in IGNORED_EXTERNAL_SYMBOLS:
                continue
            if not name.startswith(PROJECT_PREFIXES):
                continue
            # Ignore enum/struct member access after `.`
            if m.start() > 0 and stripped[m.start() - 1] == ".":
                continue
            # Ignore known Apple/SwiftUI framework symbols starting with similar prefixes
            if name.startswith("Settings") and name != "SettingsView":
                continue
            if name.startswith("Device") and name not in {
                "DeviceRepository", "DeviceListView", "DeviceListViewModel"
            }:
                continue
            if name.startswith("Remote") and name not in {
                "RemoteTheme", "RemoteCardModifier", "RemotePreferences",
                "RemoteViewModel", "RemoteMainView",
            }:
                continue
            if name not in declared_symbols:
                # Avoid flagging local generic / comment-like acronyms or constants
                if name.isupper() or len(name) < 4:
                    continue
                if (name, sf) not in missing_refs:
                    missing_refs.add((name, sf))
                    issues.append(
                        Issue(
                            "WARN",
                            "symbols",
                            sf,
                            None,
                            f"Referenced symbol '{name}' has no matching top-level declaration in project Swift files.",
                        )
                    )

    errors = [i for i in issues if i.severity == "ERROR"]
    warnings = [i for i in issues if i.severity == "WARN"]

    print("=" * 72)
    print("UniversalTVRemote Static Verification Report")
    print("=" * 72)
    print(f"Root:              {root}")
    print(f"Swift files:       {len(swift_files)} ({len(app_swift_files)} app/config, {len(test_swift_files)} tests)")
    print(f"Swift lines:       {total_lines} ({app_lines} app/config, {test_lines} tests)")
    print(f"Declared symbols:  {len(declared_symbols)}")
    print(f"Info.plist files:  {len(plist_files)}")
    print(f"Asset JSON files:  {len(json_files)}")
    print(f"YAML files:        {sum(1 for y in yaml_targets if y.exists())}/{len(yaml_targets)} (PyYAML={'yes' if HAS_PYYAML else 'fallback'})")
    print("-" * 72)

    if warnings:
        print(f"\nWarnings ({len(warnings)}):")
        for w in warnings:
            print("  " + w.format(root))

    if errors:
        print(f"\nErrors ({len(errors)}):")
        for e in errors:
            print("  " + e.format(root))

    print("-" * 72)
    status = "PASS" if not errors else "FAIL"
    print(f"RESULT: {status} ({len(errors)} error(s), {len(warnings)} warning(s))")
    print("=" * 72)
    return 0 if not errors else 1


def main() -> int:
    parser = argparse.ArgumentParser(description="Static verifier for UniversalTVRemote.")
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="Path to UniversalTVRemote repository root.",
    )
    parser.add_argument(
        "--strict-force-unwrap",
        action="store_true",
        help="Treat heuristic force-unwrap warnings as errors.",
    )
    args = parser.parse_args()
    return run_verification(args.root, fail_on_force_unwrap=args.strict_force_unwrap)


if __name__ == "__main__":
    raise SystemExit(main())
