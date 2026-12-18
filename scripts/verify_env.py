#!/usr/bin/env python3
"""Verify that the complete Paper workspace environment is ready."""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent

MIN_NODE_VERSION = (22, 20, 0)

REQUIRED_TEX_PACKAGES = (
    "xepersian.sty",
    "bidi.sty",
    "array.sty",
    "biblatex.sty",
    "booktabs.sty",
    "hyperref.sty",
    "geometry.sty",
    "amsmath.sty",
    "graphicx.sty",
    "xcolor.sty",
)

TEX_TOOL_LABELS = (
    "latexmk",
    "xelatex",
    "kpsewhich",
    "biber",
    "bibtex",
    "chktex",
    "latexindent",
)

REQUIRED_FONT_FILES = (
    "XB-Zar.ttf",
    "lmroman10-regular.otf",
    "lmroman10-bold.otf",
    "lmroman10-italic.otf",
    "lmroman10-bolditalic.otf",
)

LATIN_FONT_FILES = (
    "lmroman10-regular.otf",
    "lmroman10-bold.otf",
    "lmroman10-italic.otf",
    "lmroman10-bolditalic.otf",
)


def build_minimal_pdf(text: str = "Marker Verification Test") -> bytes:
    """Create a valid single-page ASCII PDF in memory for Marker smoke testing."""
    safe_text = text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
    stream = f"BT /F1 18 Tf 72 720 Td ({safe_text}) Tj ET".encode("ascii")
    objects = [
        b"1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n",
        b"2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n",
        (
            b"3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] "
            b"/Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >> endobj\n"
        ),
        (
            f"4 0 obj << /Length {len(stream)} >> stream\n".encode("ascii")
            + stream
            + b"\nendstream endobj\n"
        ),
        b"5 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> endobj\n",
    ]
    out = bytearray(b"%PDF-1.4\n")
    offsets = [0]
    for obj in objects:
        offsets.append(len(out))
        out.extend(obj)
    xref_pos = len(out)
    out.extend(f"xref\n0 {len(objects) + 1}\n".encode("ascii"))
    out.extend(b"0000000000 65535 f \n")
    for off in offsets[1:]:
        out.extend(f"{off:010d} 00000 n \n".encode("ascii"))
    out.extend(
        (
            f"trailer << /Size {len(objects) + 1} /Root 1 0 R >>\n"
            f"startxref\n{xref_pos}\n%%EOF\n"
        ).encode("ascii")
    )
    return bytes(out)


def run_cmd(
    cmd: list[str],
    *,
    cwd: Path | None = None,
    timeout: int = 300,
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        cmd,
        cwd=str(cwd or REPO_ROOT),
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
    )


def parse_semver(raw: str) -> tuple[int, int, int] | None:
    match = re.search(r"(\d+)\.(\d+)\.(\d+)", raw)
    if not match:
        return None
    return tuple(int(part) for part in match.groups())  # type: ignore[return-value]


def resolve_executable(candidates: tuple[str, ...]) -> str | None:
    for name in candidates:
        found = shutil.which(name)
        if found:
            return found
    return None


def check_executables(failures: list[str]) -> tuple[dict[str, str], int]:
    is_windows = os.name == "nt"
    required: list[tuple[str, tuple[str, ...]]] = [
        ("git", ("git",)),
        ("uv", ("uv",)),
        ("node", ("node",)),
        ("npm", ("npm.cmd", "npm") if is_windows else ("npm",)),
        ("npx", ("npx.cmd", "npx") if is_windows else ("npx",)),
        ("latexmk", ("latexmk",)),
        ("xelatex", ("xelatex",)),
        ("kpsewhich", ("kpsewhich",)),
        ("biber", ("biber",)),
        ("bibtex", ("bibtex",)),
        ("perl", ("perl",)),
        ("pandoc", ("pandoc",)),
        ("pdfinfo", ("pdfinfo",)),
        ("gs", ("gswin64c", "gswin32c", "gs") if is_windows else ("gs",)),
        ("inkscape", ("inkscape",)),
        ("chktex", ("chktex",)),
        ("latexindent", ("latexindent",)),
        ("rg", ("rg",)),
    ]

    resolved: dict[str, str] = {}
    for label, candidates in required:
        path = resolve_executable(candidates)
        if not path:
            failures.append(f"Missing required executable: {label}")
        else:
            resolved[label] = path

    if "node" in resolved:
        res = run_cmd([resolved["node"], "--version"], timeout=30)
        ver = parse_semver(res.stdout.strip())
        if res.returncode != 0 or ver is None:
            failures.append(f"Failed to query Node.js version: {res.stderr.strip()}")
        elif ver < MIN_NODE_VERSION:
            min_str = ".".join(map(str, MIN_NODE_VERSION))
            failures.append(
                f"Node.js {res.stdout.strip()} is older than required >={min_str}"
            )

    for tool in ("chktex", "latexindent"):
        if tool in resolved:
            res = run_cmd([resolved[tool], "--version"], timeout=30)
            if res.returncode != 0:
                detail = (res.stderr or res.stdout).strip().splitlines()[:3]
                failures.append(
                    f"{tool} failed `--version` (check dependencies): {' | '.join(detail)}"
                )

    return resolved, len(required)


def _norm_dir(path_str: str) -> str:
    return os.path.normcase(str(Path(path_str).resolve().parent))


def _check_windows_machine_path_shadowing(
    expected_tex_dir: str, failures: list[str]
) -> None:
    try:
        import winreg  # type: ignore[import-not-found]
    except ImportError:
        return

    try:
        with winreg.OpenKey(
            winreg.HKEY_LOCAL_MACHINE,
            r"SYSTEM\CurrentControlSet\Control\Session Manager\Environment",
        ) as key:
            machine_path, _ = winreg.QueryValueEx(key, "Path")
    except OSError:
        return

    if not isinstance(machine_path, str):
        return

    for raw_entry in machine_path.split(";"):
        entry = os.path.expandvars(raw_entry.strip().strip('"'))
        if not entry:
            continue
        entry_dir = Path(entry)
        if not entry_dir.is_dir():
            continue
        norm_entry = os.path.normcase(str(entry_dir.resolve()))
        if norm_entry == expected_tex_dir:
            return
        if (entry_dir / "xelatex.exe").is_file() or (entry_dir / "latexmk.exe").is_file():
            failures.append(
                "Windows System (Machine) PATH contains another TeX distribution at "
                f"'{entry_dir}' ahead of TeX Live, so new terminals will still invoke it. "
                "Re-run .\\setup.ps1 as Administrator (recommended) or move it below TeX Live in System Environment Variables."
            )
            return


def check_tex_distribution(resolved: dict[str, str], failures: list[str]) -> None:
    is_windows = os.name == "nt"
    xelatex = resolved.get("xelatex")
    kpsewhich = resolved.get("kpsewhich")
    if not xelatex:
        return

    xe_ver = run_cmd([xelatex, "--version"], timeout=30)
    xe_out = (xe_ver.stdout or xe_ver.stderr).strip()
    if "miktex" in xe_out.lower() or "miktex" in xelatex.lower():
        fix_hint = (
            "Re-run .\\setup.ps1 (as Administrator if MiKTeX is in System PATH) or place TeX Live ahead of MiKTeX on PATH."
            if is_windows
            else "Ensure TeX Live (not MiKTeX) is first on PATH."
        )
        failures.append(
            f"Active xelatex is MiKTeX ({xelatex}), not TeX Live. {fix_hint}"
        )
        return

    if xe_ver.returncode != 0:
        failures.append(f"Failed to query xelatex --version ({xelatex}): {xe_out}")
        return

    if "tex live" not in xe_out.lower():
        first_line = xe_out.splitlines()[0] if xe_out else "unknown output"
        failures.append(
            f"Unexpected TeX distribution for xelatex ({xelatex}): {first_line}"
        )
        return

    if kpsewhich:
        kp_ver = run_cmd([kpsewhich, "--version"], timeout=30)
        kp_out = (kp_ver.stdout or kp_ver.stderr).strip()
        if kp_ver.returncode != 0 or "miktex" in kp_out.lower():
            failures.append(
                f"kpsewhich ({kpsewhich}) is not from TeX Live: {kp_out.splitlines()[0] if kp_out else 'failed'}"
            )

    expected_dir = _norm_dir(xelatex)
    for label in TEX_TOOL_LABELS:
        tool_path = resolved.get(label)
        if not tool_path:
            continue
        if "miktex" in tool_path.lower():
            failures.append(
                f"TeX executable '{label}' resolved to MiKTeX ({tool_path}) instead of TeX Live."
            )
            continue
        if is_windows and _norm_dir(tool_path) != expected_dir:
            failures.append(
                f"TeX executable '{label}' resolved to '{tool_path}', which differs from xelatex directory '{Path(xelatex).resolve().parent}'."
            )

    if is_windows:
        _check_windows_machine_path_shadowing(expected_dir, failures)

    tlmgr = resolve_executable(("tlmgr.bat", "tlmgr") if is_windows else ("tlmgr",))
    texmf_root: Path | None = None
    if kpsewhich:
        root_res = run_cmd([kpsewhich, "-var-value=TEXMFROOT"], timeout=30)
        if root_res.returncode == 0 and root_res.stdout.strip():
            texmf_root = Path(root_res.stdout.strip())

    tlpdb = (texmf_root / "tlpkg" / "texlive.tlpdb") if texmf_root else None
    has_tlpdb = bool(tlpdb and tlpdb.is_file())

    if is_windows or has_tlpdb:
        if not tlmgr:
            failures.append("Missing tlmgr; cannot verify TeX Live scheme-full")
            return
        if is_windows and _norm_dir(tlmgr) != expected_dir:
            failures.append(
                f"tlmgr resolved to '{tlmgr}', which differs from xelatex directory '{Path(xelatex).resolve().parent}'."
            )
            return

        scheme_res = run_cmd([tlmgr, "info", "--only-installed", "scheme-full"], timeout=60)
        scheme_out = (scheme_res.stdout or "") + "\n" + (scheme_res.stderr or "")
        if scheme_res.returncode != 0 or not re.search(r"^installed:\s*Yes\b", scheme_out, re.M):
            if "cannot setup TLPDB" in scheme_out or "usermode" in scheme_out:
                return
            failures.append(
                "TeX Live is not using the required full installation scheme (scheme-full). "
                "Install it with: tlmgr install scheme-full"
            )


def check_latex_packages(failures: list[str]) -> None:
    kpsewhich = shutil.which("kpsewhich")
    if not kpsewhich:
        failures.append("Missing kpsewhich; cannot verify TeX Live packages")
        return
    for pkg in REQUIRED_TEX_PACKAGES:
        res = run_cmd([kpsewhich, pkg], timeout=30)
        if res.returncode != 0 or not res.stdout.strip():
            failures.append(f"Missing LaTeX package/file in TeX tree: {pkg}")


def check_python_env(failures: list[str]) -> Path | None:
    py_ver_file = REPO_ROOT / ".python-version"
    if not py_ver_file.is_file():
        failures.append("Missing .python-version")
        return None
    expected_prefix = py_ver_file.read_text(encoding="utf-8").strip()

    venv_dir = REPO_ROOT / ".venv"
    venv_python = (
        venv_dir / "Scripts" / "python.exe"
        if os.name == "nt"
        else venv_dir / "bin" / "python"
    )
    if not venv_python.is_file():
        failures.append(f"Missing repository virtual environment Python: {venv_python}")
        return None

    res = run_cmd(
        [
            str(venv_python),
            "-c",
            "import sys; print(f'{sys.version_info.major}.{sys.version_info.minor}')",
        ],
        timeout=30,
    )
    actual_ver = res.stdout.strip()
    if res.returncode != 0 or not expected_prefix.startswith(actual_ver):
        failures.append(
            f".venv Python version mismatch: expected {expected_prefix}, got {actual_ver or res.stderr.strip()}"
        )

    uv = shutil.which("uv")
    if uv:
        sync_check = run_cmd(
            [uv, "sync", "--frozen", "--check", "--group", "pdf"],
            timeout=60,
        )
        if sync_check.returncode != 0:
            failures.append(
                f"uv lockfile check failed: {(sync_check.stderr or sync_check.stdout).strip()}"
            )

    import_check = run_cmd(
        [
            str(venv_python),
            "-c",
            "import marker, surya, indra_ocr, onnxruntime, huggingface_hub",
        ],
        timeout=60,
    )
    if import_check.returncode != 0:
        failures.append(
            f"Python dependency import check failed: {import_check.stderr.strip()}"
        )

    return venv_python


def check_marker_pdf(venv_python: Path | None, failures: list[str]) -> None:
    if not venv_python:
        return
    marker_bin = (
        venv_python.parent / "marker_single.exe"
        if os.name == "nt"
        else venv_python.parent / "marker_single"
    )
    if not marker_bin.is_file():
        failures.append(f"Missing marker_single executable in .venv: {marker_bin}")
        return

    with tempfile.TemporaryDirectory(prefix="paper-marker-verify-") as tmp:
        pdf_path = Path(tmp) / "smoke test.pdf"
        pdf_path.write_bytes(build_minimal_pdf("Marker Verification Test"))
        res = run_cmd(
            [
                str(marker_bin),
                str(pdf_path),
                "--mode",
                "fast",
                "--disable_image_extraction",
                "--stdout",
            ],
            timeout=300,
        )
        if res.returncode != 0:
            tail = (res.stderr or res.stdout).strip().splitlines()[-8:]
            failures.append(f"Marker PDF smoke test failed: {' | '.join(tail)}")
        elif "Marker" not in res.stdout:
            failures.append(
                f"Marker PDF smoke test returned unexpected output: {res.stdout[:200]!r}"
            )


def check_skills(venv_python: Path | None, failures: list[str]) -> list[str]:
    lock_path = REPO_ROOT / "skills-lock.json"
    if not lock_path.is_file():
        failures.append("Missing skills-lock.json")
        return []

    data = json.loads(lock_path.read_text(encoding="utf-8"))
    skills = list(data.get("skills", {}).keys())
    if not skills:
        failures.append("skills-lock.json contains no skills")
        return []

    for name in skills:
        skill_md = REPO_ROOT / ".agents" / "skills" / name / "SKILL.md"
        if not skill_md.is_file():
            failures.append(f"Missing installed skill: {skill_md}")

    if "virastar" in skills and venv_python:
        audit_script = (
            REPO_ROOT / ".agents" / "skills" / "virastar" / "scripts" / "audit_virastar.py"
        )
        if not audit_script.is_file():
            failures.append(f"Missing Virastar audit script: {audit_script}")
        else:
            res = run_cmd([str(venv_python), str(audit_script), "--version"], timeout=30)
            if res.returncode != 0:
                failures.append(f"Virastar script failed: {res.stderr.strip()}")

    return skills


def check_fonts(failures: list[str]) -> None:
    fonts_dir = REPO_ROOT / "fonts"
    for fname in REQUIRED_FONT_FILES:
        if not (fonts_dir / fname).is_file():
            failures.append(f"Missing bundled font file: {fonts_dir / fname}")

    kpsewhich = shutil.which("kpsewhich")
    if kpsewhich:
        for fname in LATIN_FONT_FILES:
            res = run_cmd([kpsewhich, fname], timeout=30)
            if res.returncode != 0 or not res.stdout.strip():
                failures.append(
                    f"TeX cannot resolve Latin OpenType font via kpsewhich: {fname}"
                )


def inspect_build_logs(failures: list[str]) -> None:
    log_path = REPO_ROOT / "build" / "main.log"
    blg_path = REPO_ROOT / "build" / "main.blg"

    if not log_path.is_file():
        failures.append("Missing build/main.log after latexmk")
    else:
        log_text = log_path.read_text(encoding="utf-8", errors="replace")
        if "Missing character:" in log_text:
            failures.append("build/main.log reports missing character glyphs")
        if re.search(
            r"LaTeX Warning: (?:Reference|Citation) .* undefined|There were undefined references",
            log_text,
        ):
            failures.append("build/main.log reports undefined references or citations")

    if not blg_path.is_file():
        failures.append("Missing build/main.blg after latexmk")
    else:
        blg_text = blg_path.read_text(encoding="utf-8", errors="replace")
        if re.search(r"^\[\d+\]\s+.*>\s+ERROR\s+-", blg_text, flags=re.MULTILINE):
            failures.append("build/main.blg reports Biber errors")


def save_diagnostic_log(
    name: str, cmd: list[str], res: subprocess.CompletedProcess[str]
) -> Path:
    """Persist complete command stdout/stderr for post-failure inspection."""
    log_dir = REPO_ROOT / ".cache" / "logs"
    log_dir.mkdir(parents=True, exist_ok=True)
    log_file = log_dir / f"verify-{name}.log"
    parts = [
        f"Command: {' '.join(cmd)}",
        f"Return code: {res.returncode}",
        "",
        "=== STDOUT ===",
        res.stdout or "",
        "",
        "=== STDERR ===",
        res.stderr or "",
    ]
    log_file.write_text("\n".join(parts), encoding="utf-8", errors="replace")
    return log_file


_FILE_LINE_ERROR_RE = re.compile(
    r"^(?P<file>(?:[A-Za-z]:)?[^:\r\n]+\.(?:tex|sty|cls|def|ltx|fd|bib|cfg|clo|bbx|cbx|lbx)):"
    r"(?P<line>\d+):\s*(?P<msg>.+)$"
)
_WARNING_PREFIX_RE = re.compile(
    r"^(?:LaTeX|Package|Class)\s+.*Warning:|^(?:Overfull|Underfull)\s+\\"
)


def extract_first_latex_error(
    log_text: str, stdout_text: str = "", stderr_text: str = ""
) -> str | None:
    """Extract the first actionable fatal LaTeX/XeTeX/Biber error, ignoring warnings."""
    for source in (log_text, stdout_text, stderr_text):
        if not source:
            continue
        lines = source.splitlines()
        for idx, raw_line in enumerate(lines):
            line = raw_line.strip()
            if not line or _WARNING_PREFIX_RE.match(line):
                continue

            m = _FILE_LINE_ERROR_RE.match(line)
            if m:
                snippet = [line]
                for offset in range(1, 4):
                    if idx + offset >= len(lines):
                        break
                    nxt = lines[idx + offset].strip()
                    if not nxt:
                        continue
                    snippet.append(nxt)
                    if nxt.startswith("l."):
                        break
                return " | ".join(snippet)

            if line.startswith("! "):
                snippet = [line]
                for offset in range(1, 4):
                    if idx + offset >= len(lines):
                        break
                    nxt = lines[idx + offset].strip()
                    if nxt.startswith("l."):
                        snippet.append(nxt)
                        break
                    if nxt and len(snippet) < 2:
                        snippet.append(nxt)
                return " | ".join(snippet)

        for raw_line in lines:
            line = raw_line.strip()
            if re.match(r"^\[\d+\]\s+.*>\s+ERROR\s+-", line):
                return line

    return None


def _extract_latex_log_errors(log_path: Path) -> list[str]:
    if not log_path.is_file():
        return []
    text = log_path.read_text(encoding="utf-8", errors="replace")
    first = extract_first_latex_error(text)
    return [first] if first else []


def check_xepersian_smoke(failures: list[str]) -> Path | None:
    """Run a minimal XePersian + array + tabular smoke test isolated from build/."""
    xelatex = shutil.which("xelatex")
    if not xelatex:
        return None

    font_dir = (REPO_ROOT / "fonts").resolve().as_posix() + "/"
    tex_source = (
        "\\documentclass{article}\n"
        "\\usepackage{array}\n"
        "\\usepackage{xepersian}\n"
        "\\providecommand{\\UseMathForPositioningText}{}\n"
        f"\\settextfont[Path={font_dir}]{{XB-Zar.ttf}}\n"
        "\\begin{document}\n"
        "آزمایش \\begin{tabular}{@{}cc@{}} الف & ب \\\\ \\end{tabular}\n"
        "\\end{document}\n"
    )

    with tempfile.TemporaryDirectory(prefix="paper-xep-smoke-") as tmp:
        tmp_dir = Path(tmp)
        tex_path = tmp_dir / "smoke.tex"
        tex_path.write_text(tex_source, encoding="utf-8")
        cmd = [
            xelatex,
            "-interaction=nonstopmode",
            "-halt-on-error",
            "-file-line-error",
            "smoke.tex",
        ]
        res = run_cmd(cmd, cwd=tmp_dir, timeout=120)
        diag_log = save_diagnostic_log("xepersian-smoke", cmd, res)

        smoke_log_path = tmp_dir / "smoke.log"
        smoke_log_text = (
            smoke_log_path.read_text(encoding="utf-8", errors="replace")
            if smoke_log_path.is_file()
            else ""
        )
        smoke_pdf = tmp_dir / "smoke.pdf"
        if res.returncode != 0 or not smoke_pdf.is_file() or smoke_pdf.stat().st_size == 0:
            first_err = extract_first_latex_error(smoke_log_text, res.stdout, res.stderr)
            if not first_err:
                tail = (res.stderr or res.stdout).strip().splitlines()[-5:]
                first_err = " | ".join(tail) if tail else f"exit code {res.returncode}"
            failures.append(
                f"XePersian tabular smoke test failed: {first_err} (full log: {diag_log})"
            )
        return diag_log


def check_latexmk_build(failures: list[str]) -> Path | None:
    latexmk = shutil.which("latexmk")
    if not latexmk:
        return None
    cmd = [latexmk]
    res = run_cmd(cmd, cwd=REPO_ROOT, timeout=300)
    diag_log = save_diagnostic_log("latexmk", cmd, res)
    if res.returncode != 0:
        log_path = REPO_ROOT / "build" / "main.log"
        log_text = (
            log_path.read_text(encoding="utf-8", errors="replace")
            if log_path.is_file()
            else ""
        )
        first_err = extract_first_latex_error(log_text, res.stdout, res.stderr)
        if not first_err:
            tail = (res.stderr or res.stdout).strip().splitlines()[-8:]
            first_err = " | ".join(tail) if tail else f"exit code {res.returncode}"
        failures.append(
            f"latexmk compilation failed: {first_err} (full log: {diag_log})"
        )
        return diag_log

    pdf_out = REPO_ROOT / "build" / "main.pdf"
    if not pdf_out.is_file() or pdf_out.stat().st_size == 0:
        failures.append(
            f"Expected PDF output build/main.pdf is missing or empty (full log: {diag_log})"
        )
        return diag_log

    pdfinfo = shutil.which("pdfinfo")
    if pdfinfo:
        info = run_cmd([pdfinfo, str(pdf_out)], timeout=30)
        if info.returncode != 0 or not re.search(r"^Pages:\s+[1-9]\d*", info.stdout, re.M):
            failures.append("build/main.pdf failed pdfinfo page count validation")

    inspect_build_logs(failures)
    return diag_log


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Verify Paper workspace environment.")
    parser.add_argument(
        "--skip-marker",
        action="store_true",
        help="Skip Marker PDF smoke test (intended only for targeted test runs).",
    )
    parser.add_argument(
        "--skip-latexmk",
        action="store_true",
        help="Skip full latexmk build check (intended only for targeted test runs).",
    )
    parser.add_argument(
        "--smoke-only",
        action="store_true",
        help="Run toolchain checks and smoke tests without full manuscript latexmk build.",
    )
    parser.add_argument(
        "--verify-only",
        action="store_true",
        help="Verification-only mode (default behavior; never installs or downloads dependencies).",
    )
    args = parser.parse_args(argv)
    if args.smoke_only:
        args.skip_latexmk = True

    failures: list[str] = []
    print(f"[verify] Workspace root: {REPO_ROOT}")

    resolved, total_required = check_executables(failures)
    print(f"[verify] Executables resolved: {len(resolved)}/{total_required}")

    check_tex_distribution(resolved, failures)
    check_latex_packages(failures)
    venv_python = check_python_env(failures)
    skills = check_skills(venv_python, failures)
    print(f"[verify] Skills verified from lockfile: {len(skills)}")

    check_fonts(failures)

    print("[verify] Running XePersian tabular smoke test...")
    check_xepersian_smoke(failures)

    if not args.skip_marker:
        print("[verify] Running Marker PDF smoke test...")
        check_marker_pdf(venv_python, failures)

    if not args.skip_latexmk:
        print("[verify] Compiling repository with plain latexmk...")
        check_latexmk_build(failures)

    if failures:
        print("\n[verify] FAILED:", file=sys.stderr)
        for item in failures:
            print(f"  - {item}", file=sys.stderr)
        return 1

    print("[verify] All checks passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
