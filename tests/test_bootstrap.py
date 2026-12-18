"""Automated tests for bootstrap scripts and environment verification."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "scripts"))

import verify_env  # noqa: E402


class BootstrapScriptsTest(unittest.TestCase):
    def test_setup_sh_syntax_and_requirements(self) -> None:
        setup_sh = REPO_ROOT / "setup.sh"
        self.assertTrue(setup_sh.is_file(), "Missing setup.sh")
        text = setup_sh.read_text(encoding="utf-8")

        for expected in (
            "ubuntu",
            "debian",
            "fedora",
            "arch",
            "Darwin",
            "mactex-no-gui",
            "texlive-full",
            "texlive-scheme-full",
            "texlive-meta",
            "texlive-langarabic",
            "uv sync --frozen --group pdf",
            "npx --yes skills install --frozen-lockfile",
            "IndraRecognitionPredictor",
            "scripts/verify_env.py",
        ):
            self.assertIn(expected, text)

        self.assertNotIn("/home/nedamani", text)

        if os.name != "nt" and shutil.which("bash"):
            res = subprocess.run(
                ["bash", "-n", str(setup_sh)],
                capture_output=True,
                text=True,
            )
            self.assertEqual(res.returncode, 0, f"bash -n failed: {res.stderr}")

    def test_setup_ps1_structure_and_parser(self) -> None:
        setup_ps1 = REPO_ROOT / "setup.ps1"
        self.assertTrue(setup_ps1.is_file(), "Missing setup.ps1")
        text = setup_ps1.read_text(encoding="utf-8")

        for expected in (
            "$PSScriptRoot",
            "winget",
            "scheme-full",
            "astral-sh.uv",
            "OpenJS.NodeJS.LTS",
            "StrawberryPerl.StrawberryPerl",
            "JohnMacFarlane.Pandoc",
            "oschwartz10612.Poppler",
            "ArtifexSoftware/ghostpdl-downloads",
            "gswin64c",
            "Inkscape.Inkscape",
            "BurntSushi.ripgrep.MSVC",
            "uv sync --frozen --group pdf",
            "npx.cmd --yes skills install --frozen-lockfile",
            "IndraRecognitionPredictor",
            "verify_env.py",
            "-VerifyOnly",
            "-NoElevate",
            "-ElevatedChild",
            "-Verb RunAs",
            "-EncodedCommand",
            "1223",
            "Get-MachinePathShadowingTeXDirs",
        ):
            self.assertIn(expected, text)

        self.assertNotIn("C:\\Users\\nedamani", text)

        for ps_exe in ("pwsh", "powershell"):
            ps_path = shutil.which(ps_exe)
            if ps_path:
                parse_cmd = (
                    "$errs = $null; "
                    "[void][System.Management.Automation.Language.Parser]::ParseFile("
                    f"'{setup_ps1}', [ref]$null, [ref]$errs); "
                    "if ($errs -and $errs.Count -gt 0) { $errs | ForEach-Object { $_.Message }; exit 1 }"
                )
                res = subprocess.run(
                    [ps_path, "-NoProfile", "-Command", parse_cmd],
                    capture_output=True,
                    text=True,
                )
                self.assertEqual(
                    res.returncode,
                    0,
                    f"{ps_exe} parse failed: {res.stdout}\n{res.stderr}",
                )

    def test_setup_ps1_non_ascii_and_spaces_encoded_command(self) -> None:
        if os.name != "nt":
            self.skipTest("Windows-only PowerShell EncodedCommand test")
        import base64

        for ps_exe in ("pwsh", "powershell"):
            ps_path = shutil.which(ps_exe)
            if not ps_path:
                continue
            with tempfile.TemporaryDirectory(prefix="paper آزمون ") as tmp:
                script = Path(tmp) / "echo args.ps1"
                script.write_text(
                    "param([switch]$VerifyOnly, [string]$CallerWorkingDirectory)\n"
                    "Write-Output \"OK|$VerifyOnly|$CallerWorkingDirectory\"\n",
                    encoding="utf-8",
                )
                wd_lit = str(tmp).replace("'", "''")
                sc_lit = str(script).replace("'", "''")
                cmd = f"Set-Location -LiteralPath '{wd_lit}'; & '{sc_lit}' -VerifyOnly -CallerWorkingDirectory '{wd_lit}'"
                encoded = base64.b64encode(cmd.encode("utf-16-le")).decode("ascii")
                res = subprocess.run(
                    [ps_path, "-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", encoded],
                    capture_output=True,
                    text=True,
                    encoding="utf-8",
                    errors="replace",
                )
                self.assertEqual(res.returncode, 0, res.stderr)
                self.assertIn(f"OK|True|{tmp}", res.stdout)


class VerifyEnvUnitTest(unittest.TestCase):
    def test_build_minimal_pdf(self) -> None:
        pdf = verify_env.build_minimal_pdf("Smoke Test")
        self.assertTrue(pdf.startswith(b"%PDF-1.4\n"))
        self.assertIn(b"(Smoke Test) Tj", pdf)
        self.assertTrue(pdf.rstrip().endswith(b"%%EOF"))

    def test_parse_semver(self) -> None:
        self.assertEqual(verify_env.parse_semver("v22.23.4"), (22, 23, 4))
        self.assertEqual(verify_env.parse_semver("v24.0.1-rc.1"), (24, 0, 1))
        self.assertIsNone(verify_env.parse_semver("invalid"))

    def test_skills_lockfile_present_and_installed(self) -> None:
        lock = json.loads((REPO_ROOT / "skills-lock.json").read_text(encoding="utf-8"))
        self.assertGreater(len(lock.get("skills", {})), 0)
        failures: list[str] = []
        skills = verify_env.check_skills(Path(sys.executable), failures)
        self.assertEqual(failures, [])
        self.assertEqual(set(skills), set(lock["skills"].keys()))

    def test_bundled_fonts_present(self) -> None:
        failures: list[str] = []
        verify_env.check_fonts(failures)
        self.assertEqual(failures, [])

    def test_inspect_build_logs_detects_issues(self) -> None:
        orig_root = verify_env.REPO_ROOT
        try:
            with tempfile.TemporaryDirectory() as tmp:
                tmp_root = Path(tmp)
                (tmp_root / "build").mkdir()
                verify_env.REPO_ROOT = tmp_root

                (tmp_root / "build" / "main.log").write_text("Output written on build/main.pdf\n", encoding="utf-8")
                (tmp_root / "build" / "main.blg").write_text("[0] INFO - OK\n", encoding="utf-8")
                failures: list[str] = []
                verify_env.inspect_build_logs(failures)
                self.assertEqual(failures, [])

                (tmp_root / "build" / "main.log").write_text(
                    "Missing character: There is no X\nLaTeX Warning: Reference `sec:x' on page 1 undefined\n",
                    encoding="utf-8",
                )
                (tmp_root / "build" / "main.blg").write_text("[12] Biber.pm:100> ERROR - Bad bib\n", encoding="utf-8")
                failures = []
                verify_env.inspect_build_logs(failures)
                self.assertEqual(len(failures), 3)
        finally:
            verify_env.REPO_ROOT = orig_root

    def test_verify_env_cwd_independent_help(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            res = subprocess.run(
                [sys.executable, str(REPO_ROOT / "scripts" / "verify_env.py"), "--help"],
                cwd=tmp,
                capture_output=True,
                text=True,
            )
            self.assertEqual(res.returncode, 0)
            self.assertIn("Verify Paper workspace environment", res.stdout)

    def test_extract_first_latex_error_distinguishes_warnings_and_file_line(self) -> None:
        sample_log = "\n".join(
            [
                "Underfull \\hbox (badness 10000) in paragraph at lines 10--12",
                "LaTeX Warning: Citation 'Foo' on page 1 undefined on input line 14.",
                "Package hyperref Warning: Token not allowed in a PDF string.",
                "assets/figures/door-timeline.tex:3: Undefined control sequence.",
                "\\@tabular ...eginR \\fi \\UseMathForPositioningText ",
                "l.3 \\begin{tabular}{@{}rccccr@{}}",
            ]
        )
        err = verify_env.extract_first_latex_error(sample_log)
        self.assertIsNotNone(err)
        assert err is not None
        self.assertIn("assets/figures/door-timeline.tex:3: Undefined control sequence.", err)
        self.assertIn("UseMathForPositioningText", err)
        self.assertNotIn("LaTeX Warning", err)
        self.assertNotIn("Underfull", err)

        warnings_only = (
            "LaTeX Warning: Reference `sec:x' on page 1 undefined.\n"
            "Overfull \\hbox (12.0pt too wide) in paragraph at lines 1--2\n"
        )
        self.assertIsNone(verify_env.extract_first_latex_error(warnings_only))

    def test_xepersian_smoke_and_document_error_extraction(self) -> None:
        if not shutil.which("xelatex"):
            self.skipTest("xelatex not available")

        failures: list[str] = []
        diag_log = verify_env.check_xepersian_smoke(failures)
        self.assertEqual(failures, [])
        self.assertIsNotNone(diag_log)
        assert diag_log is not None
        self.assertTrue(diag_log.is_file())

        # Verify document-level error reporting extracts exact file and line number.
        with tempfile.TemporaryDirectory(prefix="paper-doc-err-") as tmp:
            tmp_dir = Path(tmp)
            bad_tex = tmp_dir / "doc_err.tex"
            bad_tex.write_text(
                "\\documentclass{article}\n"
                "\\begin{document}\n"
                "\\nonexistentdocumentmacro\n"
                "\\end{document}\n",
                encoding="utf-8",
            )
            res = verify_env.run_cmd(
                ["xelatex", "-interaction=nonstopmode", "-halt-on-error", "-file-line-error", "doc_err.tex"],
                cwd=tmp_dir,
                timeout=60,
            )
            self.assertNotEqual(res.returncode, 0)
            log_text = (tmp_dir / "doc_err.log").read_text(encoding="utf-8", errors="replace")
            extracted = verify_env.extract_first_latex_error(log_text, res.stdout, res.stderr)
            self.assertIsNotNone(extracted)
            assert extracted is not None
            self.assertIn("doc_err.tex:3: Undefined control sequence.", extracted)


if __name__ == "__main__":
    unittest.main()
