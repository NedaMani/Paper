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
    "biblatex.sty",
    "booktabs.sty",
    "hyperref.sty",
    "geometry.sty",
    "amsmath.sty",
    "graphicx.sty",
    "xcolor.sty",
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


def check_executables(failures: list[str]) -> dict[str, str]:
    is_windows = os.name == "nt"
    required: list[tuple[str, tuple[str, ...]]] = [
        ("git", ("git",)),
        ("uv", ("uv",)),
        ("node", ("node",)),
        ("npm", ("npm.cmd", "npm") if is_windows else ("npm",)),
        ("npx", ("npx.cmd", "npx") if is_windows else ("npx",)),
        ("latexmk", ("latexmk",)),
        ("xelatex", ("xelatex",)),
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

    return resolved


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


def check_latexmk_build(failures: list[str]) -> None:
    latexmk = shutil.which("latexmk")
    if not latexmk:
        return
    res = run_cmd([latexmk], cwd=REPO_ROOT, timeout=300)
    if res.returncode != 0:
        tail = (res.stderr or res.stdout).strip().splitlines()[-12:]
        failures.append(f"latexmk compilation failed: {' | '.join(tail)}")
        return

    pdf_out = REPO_ROOT / "build" / "main.pdf"
    if not pdf_out.is_file() or pdf_out.stat().st_size == 0:
        failures.append("Expected PDF output build/main.pdf is missing or empty")
        return

    pdfinfo = shutil.which("pdfinfo")
    if pdfinfo:
        info = run_cmd([pdfinfo, str(pdf_out)], timeout=30)
        if info.returncode != 0 or not re.search(r"^Pages:\s+[1-9]\d*", info.stdout, re.M):
            failures.append("build/main.pdf failed pdfinfo page count validation")

    inspect_build_logs(failures)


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
    args = parser.parse_args(argv)

    failures: list[str] = []
    print(f"[verify] Workspace root: {REPO_ROOT}")

    resolved = check_executables(failures)
    print(f"[verify] Executables resolved: {len(resolved)}/17")

    check_latex_packages(failures)
    venv_python = check_python_env(failures)
    skills = check_skills(venv_python, failures)
    print(f"[verify] Skills verified from lockfile: {len(skills)}")

    check_fonts(failures)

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
