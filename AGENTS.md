# AGENTS.md

Instructions for AI agents working in this reusable Persian academic LaTeX (`XePersian`) writing workspace.

## 1. Repository Architecture

The repository pairs reusable LaTeX, Python, and agent-skill infrastructure (`main.tex`, `config/`, `fonts/`, `.latexmkrc`, `pyproject.toml`, `skills-lock.json`) with **replaceable example manuscript content** (`config/metadata.tex` values, `sections/`, `assets/`, `bibliography/references.bib`, and PDFs in `references/`). Replace, rename, or reorganize example files freely for any discipline, methodology, or manuscript length.

- `main.tex`: Root `10pt` `a4paper` `article` assembling `config/*`, `paperfrontpage`, `\twocolumn` body (`7mm` `\columnsep`), `\addbibresource{bibliography/references.bib}`, optional appendices, and `\paperbibliography`.
- `config/`: Modular preamble loaded in strict order by `main.tex`:
  - `metadata.tex`: `\PaperTitle`, `\PaperSubtitle`, `\PaperAuthor`, `\PaperSupervisor`, `\AuthorAffiliation`, `\AuthorEmail`, `\SupervisorAffiliation`, `\SupervisorEmail`, and `\PaperKeywords`.
  - `packages.tex`: `geometry`, `amsmath`, `amssymb`, `array`, `booktabs`, `graphicx`, `xcolor`, `biblatex` (`backend=biber,style=numeric,sorting=none`), `hyperref` (`hidelinks`), and `xepersian` (must remain last).
  - `typography.tex`: Font setup (`XB-Zar.ttf`, `lmroman10-*.otf`), `\tracinglostchars=2`, disabled hyphenation, and `\english`, `\decimal`, `\paperref`.
  - `layout.tex`: `\hypersetup`, spacing, custom `\section`/`\subsection` styling, `paperfrontpage`/`\papertitleblock`, table helpers (`P{width}`, `\displayhead`, `\study`), and bilingual bibliography splitting (`\paperbibliography`, `\restorefullpageheight`).
- `sections/`: Modular chapter `.tex` files included via `\input{sections/...}` in `main.tex`.
- `assets/`: Standalone float `.tex` files (`assets/figures/` and `assets/tables/`) included from sections.
- `bibliography/references.bib`: `biblatex` database.
- `fonts/`: Bundled `XB-Zar.ttf` and `lmroman10-{regular,bold,italic,bolditalic}.otf`.
- `references/` *(PDFs gitignored via `/references/*.pdf`)*: Local directory for source PDFs.
- `.cache/references/` *(gitignored via `/.cache/`)*: Persistent local cache of Marker-converted Markdown files (`<pdf-stem>/<pdf-stem>.md`).
- `skills-lock.json` & `.agents/skills/` *(installed dirs gitignored via `**/skills/`)*: Declared and installed research, writing, and editing skills.
- `pyproject.toml`, `uv.lock`, `.python-version`, `.venv/` *(gitignored)*: Python 3.12 + `uv` environment providing `marker-pdf` in the `pdf` dependency group.
- `setup.sh`, `setup.ps1`, `scripts/verify_env.py`: Cross-platform environment bootstrap and verification scripts.
- `build/` *(gitignored)*: Compilation outputs (`main.pdf` and LaTeX/Biber intermediates).

## 2. Skills & Task Routing

Read the relevant `SKILL.md` under `.agents/skills/<skill>/SKILL.md` when invoking a skill (if `.agents/skills/` is missing on a fresh clone, restore the skills declared in `skills-lock.json`). Apply skills flexibly based on the task:

- **Persian writing, rewriting, translation & LaTeX editing — `virastar` (required)**: Use `virastar` whenever writing, rewriting, translating into academic Persian, copyediting, or auditing Persian `.tex` sections, captions, tables, or glossaries.
  - Deterministic checks run via `uv run --no-sync python .agents/skills/virastar/scripts/audit_virastar.py --root main.tex` and bilingual terminology lookups via `uv run --no-sync python .agents/skills/virastar/scripts/terminology.py "<term>"`.
  - Project macros and house conventions in `config/` and this `AGENTS.md` take precedence over generic defaults.
- **Literature discovery — `research-lookup`**: Gather external scholarly literature, competing evidence, and citation metadata when local files in `references/` are insufficient (requires network/API setup described in its `SKILL.md`).
- **Deep single-paper reading — `nature-paper-xray`**: Reconstruct a complex source paper's design choices, equations, worked numerical examples, and evidence boundaries before citing or building on it.
- **Research ideation — `scientific-brainstorming`**: Explore and stress-test research questions, hypotheses, or alternative explanations early in a project.
- **Methodological & claim appraisal — `scientific-critical-thinking`**: Evaluate study designs, confounders, statistical validity, causal language, and evidence strength.
- **Argument & section framing — `nature-writing`**: Use for argument architecture, narrative flow, and claim compression; author final Persian prose and `XePersian` markup through `virastar` rather than English-only formatting rules.
- **Pre-submission review — `peer-review`**: Audit claim–evidence alignment, reporting completeness, methods/reproducibility, figures/tables, and citations (observe its authorization/confidentiality gates for external manuscripts).

## 3. PDF Sources & Marker Conversion Cache

Python tooling is managed with `uv` (`marker-pdf` lives under `[dependency-groups] pdf` in `pyproject.toml`):
- **Environment sync**: `uv sync --group pdf` (avoid bare `uv sync`, which omits the `pdf` group).
- **Cache-first rule**: Before converting or reading any PDF in `references/`, check `.cache/references/` (for `.cache/references/<pdf-stem>/<pdf-stem>.md`) and `references/` for existing Markdown output. **Preserve and reuse previously converted Markdown files** instead of re-converting or repeatedly parsing PDFs.
- **Full-document conversion** (writes `<pdf-stem>/<pdf-stem>.md`, `_meta.json`, and images under `.cache/references/`):
  ```bash
  # Single PDF (add --disable_image_extraction if extracted figures are not needed)
  uv run --group pdf marker_single "references/<file>.pdf" --output_dir .cache/references

  # Batch conversion (resumable; skips files with existing outputs)
  uv run --group pdf marker references --output_dir .cache/references --skip_existing
  ```
- **Targeted page inspection**: To inspect specific pages without writing a partial file into the full-document cache, stream to stdout (0-indexed pages):
  ```bash
  uv run --group pdf marker_single "references/<file>.pdf" --page_range "0,2-5" --stdout
  ```
- **Mode selection**: `--mode auto` (default) selects `fast` on CPU/MPS and `balanced` on CUDA GPUs; pass `--mode balanced` or `--mode vllm` for dense equations, complex tables, or scanned PDFs, or `--mode no_ocr` for fast born-digital text extraction.

## 4. Customizing the Template for a New Paper

- **Metadata & cover (`config/metadata.tex`, `config/layout.tex`)**: Populate `\PaperTitle`, `\PaperAuthor`, `\PaperKeywords`, and optional fields (`{}` hides empty values via `\ifdefempty` for `\PaperSubtitle`, `\PaperSupervisor`, and affiliation/email macros). Edit `\papertitleblock` in `config/layout.tex` to change cover role labels (currently `دانشجو` and `استاد راهنما`) or front-page layout.
- **Sections & layout (`main.tex`, `sections/`, `config/packages.tex`, `config/layout.tex`)**: Add, remove, rename, or reorder `\input{sections/...}` calls in `main.tex`. Keep the abstract inside `paperfrontpage`, body sections after `\twocolumn` (or remove `\twocolumn` for a single-column paper), and optional appendices before `\paperbibliography` (preceded by `\clearpage` if starting on a new page). Adjust margins in `config/packages.tex` and line/column spacing in `config/layout.tex`.
- **Fonts (`config/typography.tex`, `fonts/`)**: `XB-Zar.ttf` provides only the regular weight (`Path=fonts/,AutoFakeBold=2,AutoFakeSlant=0.2`). When switching to a font family with dedicated bold/italic files, update `\settextfont`, `\setdigitfont`, and `\setlatintextfont` accordingly.
- **Figures (`assets/figures/`)**: Create pure-LaTeX figures (`tabular`, `picture` inside `\begin{latin}...\end{latin}`) or embed external images via `\includegraphics` (`graphicx` is preloaded). Use `figure*` (`[t]` or `[tp]`) to span two columns, or `figure` for single-column placement.
- **Tables (`assets/tables/`)**: Use `table*` (full width) or `table` (single column) with `booktabs` (`\toprule`, `\midrule`, `\bottomrule`, `\addlinespace`), `P{width}` (`>{\raggedleft\arraybackslash}p{#1}`) for RTL wrapped columns, and `\displayhead{...}` for column headers (plus `\study{...}` if needed). Place table notes in `\par\smallskip\begin{minipage}{.95\linewidth}\footnotesize ... \end{minipage}` below `\end{tabular}`.
- **Bibliography (`bibliography/references.bib`, `config/packages.tex`, `config/layout.tex`)**: Replace example entries; tag Persian entries with `keywords = {persian}` so `\paperbibliography` prints them first in RTL under `\section*{منابع}`, followed by non-Persian entries inside `\begin{latin}\raggedright ...\end{latin}`. Pass optional font/spacing overrides via `\paperbibliography[...]` (as in `main.tex`) or adjust `biblatex` style/sorting in `config/packages.tex`.

## 5. LaTeX Conventions & XeLaTeX Build Commands

### Build Configuration (`.latexmkrc`) & Commands
`.latexmkrc` configures `$pdf_mode = 5` (XeLaTeX → `.xdv` → `xdvipdfmx` → `.pdf`), `$out_dir = 'build'`, `@default_files = ('main.tex')`, and `$xelatex = 'xelatex -halt-on-error -file-line-error %O %S'`.
- **Full build**: `latexmk`
- **Clean artifacts**: `latexmk -c` (keep `build/main.pdf`) or `latexmk -C` (remove all outputs in `build/`)
- **Manual fallback**:
  ```bash
  xelatex -halt-on-error -file-line-error -output-directory=build main.tex && \
  biber build/main && \
  xelatex -halt-on-error -file-line-error -output-directory=build main.tex && \
  xelatex -halt-on-error -file-line-error -output-directory=build main.tex
  ```

### Structural Conventions
- **Include order**: Preserve `main.tex` preamble order (`config/metadata` → `\IfFormatAtLeastTF{2026-06-01}{}{\usepackage{array}[=v2.6]}` → `config/packages` → `config/typography` → `config/layout`) and keep `xepersian` last in `config/packages.tex`.
- **Output paths**: Do not hardcode `build/` inside `.tex` files; build with `latexmk` (or `-output-directory=build`) so outputs do not clutter the project root.
- **Labels & cross-references**: Use `sec:`, `eq:`, `fig:`, `tab:` prefixes and bind Persian nouns with `~` (e.g., `بخش~\ref{sec:label}`, `معادلهٔ~\eqref{eq:label}`, `شکل~\ref{fig:label}`, `جدول~\ref{tab:label}`).
- **Optional patterns from the example manuscript**: Non-floating callout boxes use `\begin{center}\fbox{\begin{minipage}{.89\linewidth}\small ... \end{minipage}}\end{center}`, and structured definition/glossary items keep headings attached to definitions with `\par\penalty10000\noindent`.

## 6. Persian Typography, RTL/LTR & Math Formatting

- **Inline LTR**: Wrap Latin words, acronyms, and identifiers in `\lr{...}` (or `\english{...}`). Wrap parenthetical Latin glosses in `\mbox{(\lr{...})}` when needed to avoid awkward RTL line splits.
- **Multi-line LTR**: Wrap LTR blocks (diagrams, non-Persian bibliography, multi-line code) in `\begin{latin}...\end{latin}`.
- **Citations in prose**: Always cite using `\paperref{key}` (or `\paperref{key1,key2}`), defined as `\lr{\mbox{\cite{#1}}}` so numeric brackets stay LTR and unbroken. Never use bare `\cite{...}` in RTL text.
- **Numbers & decimals**: Format Persian decimals using momayyez `٫` (`U+066B`) inside `\decimal{...}` (`\lr{\persianfont #1}`, e.g., `\decimal{۰٫۵}`). Write standalone integers in Persian prose/tables with Persian digits (`۱۰`, `۲۵`), and use ASCII digits inside math expressions (`10^3`, `p < 0.05`).
- **Math**: Use `\(...\)` for inline math (wrap compact relations in `\mbox{\(...\)}`, e.g., `\mbox{\(x < 1\)}`, to prevent bidi/line-break splits) and `\[ ... \]`, `equation`, or `align` for display math.
- **Subsection numbering**: `main.tex` redefines `\thesubsection` using `\texorpdfstring{\lr{\persianfont\thesection.\arabic{subsection}}}{\thesection.\arabic{subsection}}` so section.subsection labels render LTR in Persian digits while keeping plain PDF bookmarks.
- **Persian orthography**: Hyphenation is disabled globally (`\hyphenpenalty=10000`, `\exhyphenpenalty=10000`) and `\tracinglostchars=2` flags missing glyphs. Use Persian `ی`/`ک`, conservative ZWNJ (`‌`, `U+200C`) in prefixes/suffixes/established compounds (`می‌شود`, `نمی‌کند`, `به‌طور`, `ازاین‌رو`, `برنامه‌ریزی`), ezafe hamze (`هٔ`, e.g., `مقالهٔ`, `دادهٔ`), Persian punctuation (`،`, `؛`, `؟`, `«...»`), and en-dash (`–`) in compound pairs.

## 7. Bibliography & Academic Integrity

- **BibTeX schema (`bibliography/references.bib`)**: With the default `biblatex` settings, use `date` (not `year`), `journaltitle` (not `journal`) for `@article`, `booktitle` for `@inproceedings`, double-braced `title = {{...}}`, en-dash page ranges (`pages = {10--25}`) or `eid`, and `doi` (`url` / `eprinttype = {arxiv}`, `eprint` when applicable). Keep `.bib` entries synchronized with in-text `\paperref{...}` calls (no undefined keys; prune uncited entries).
- **Scholarly & verification standards**:
  - Verify every citation, equation, quantity, and cited detail against primary sources (reusing cached Markdown in `.cache/references/` before consulting PDFs); never fabricate references, data, or metrics.
  - Explicitly separate findings or claims reported by cited works, the manuscript's own analysis or contributions, and unverified hypotheses or proposed future work.
  - Preserve relevant methodological caveats and keep numbers, terminology, and definitions consistent across the abstract, body sections, figures, and tables.

## 8. Validation & Git Hygiene

- **Git hygiene**: `.gitignore` excludes `**/skills/`, `/references/*.pdf`, `/build/`, LaTeX/Biber intermediates (`*.aux`, `*.bcf`, `*.bbl`, `*.blg`, `*.fls`, `*.fdb_latexmk`, `*.log`, `*.out`, `*.run.xml`, `*.synctex.gz`, `*.xdv`), `/.venv/`, `/.cache/`, `__pycache__/`, `*.pyc`, and `*.bak*`. Remove any temporary `.bak` or scratch audit files outside `.cache/` before committing.
- **Provisioned authoring utilities**: Bootstrapped environments include `chktex` (LaTeX linting), `latexindent` (formatting), `pandoc`, Poppler (`pdfinfo`, `pdftotext`), `gs` (Ghostscript), `inkscape`, and `rg` (Ripgrep). Invoke Python utilities via `uv run --no-sync ...` (or `uv run --group pdf ...`) without requiring manual `.venv` activation.
- **Validation after edits**:
  1. For Persian prose edits, run Virastar review/checks (`uv run --no-sync python .agents/skills/virastar/scripts/audit_virastar.py --root main.tex` alongside `virastar/SKILL.md` review).
  2. For `.tex` or `.bib` edits, run `latexmk` (optionally `chktex main.tex`) and inspect `build/main.log` and `build/main.blg` to confirm exit code `0`, zero missing glyph warnings (`\tracinglostchars=2`), zero undefined references/citations, zero overfull `\hbox`es, zero Biber errors/warnings, and clean pagination around `\clearpage`, two-column floats (`figure*`/`table*`), and `\paperbibliography`.
  3. To verify the complete workspace environment end-to-end, run `uv run --no-sync python scripts/verify_env.py`.
