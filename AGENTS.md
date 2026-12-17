# AGENTS.md

Instructions for agents working in this repository. All conventions below are grounded in the current repository files and build configuration.

## 1. Project Purpose

This repository contains a Persian-language academic review article structured as a **focused analytical narrative review** (*مرور روایی تحلیلی هدفمند*) comparing **Active Inference (AIF)** (*استنباط فعال*) and **Reinforcement Learning (RL)** (*یادگیری تقویتی*) under uncertainty and environmental volatility (`تصمیم‌گیری تحت عدم‌قطعیت در محیط‌های ناپایدار`).

- **Document format**: 10 pt A4 `article` (`main.tex`) with a single-column cover/abstract page (`paperfrontpage`), two-column body (`\twocolumn`, 7 mm `\columnsep`), unnumbered glossary appendix, and single-column bilingual bibliography (`build/main.pdf`, 19 pages).
- **Author & supervisor metadata**: Defined via macros in `config/metadata.tex`.

## 2. Directory Structure

- `main.tex`: Root document defining `\documentclass`, pre-June-2026 `array` compatibility guard, include order, `\thesubsection` override, `\addbibresource{bibliography/references.bib}`, and chapter/appendix assembly.
- `config/`: Modular preamble and styling files (included in strict order by `main.tex`):
  - `metadata.tex`: `\PaperTitle`, `\PaperSubtitle`, `\PaperAuthor`, `\PaperSupervisor`, optional `\AuthorAffiliation`, `\AuthorEmail`, `\SupervisorAffiliation`, `\SupervisorEmail`, and `\PaperKeywords`.
  - `packages.tex`: Loads `geometry`, `amsmath`, `amssymb`, `array`, `booktabs`, `graphicx`, `xcolor`, `biblatex`, `hyperref` (`hidelinks`), and `xepersian` (must remain last).
  - `typography.tex`: Sets Persian text/digit fonts and Latin font, sets `\tracinglostchars=2`, disables hyphenation, and defines `\english`, `\decimal`, `\paperref`.
  - `layout.tex`: Configures `hypersetup`, paragraph/column geometry, custom `\section`/`\subsection` styling, `paperfrontpage`/`\papertitleblock`, table helpers (`P{width}`, `\displayhead`, `\study`), and bilingual bibliography splitting (`\paperbibliography`, `\restorefullpageheight`).
- `sections/`: Manuscript chapters included in order by `main.tex`:
  - `abstract.tex`: Unnumbered abstract (`\section*{چکیده}`) and keywords (`\subsection*{واژه‌های کلیدی}`).
  - `introduction.tex` (`\label{sec:intro}`).
  - `epistemic-boundaries.tex` (`\label{sec:epistemic}`).
  - `volatility-and-timescales.tex` (`\label{sec:volatility}`).
  - `identifiability-and-confounds.tex` (`\label{sec:identifiability}`).
  - `adjudication-and-conclusion.tex` (`\label{sec:adjudication}`).
  - `appendices.tex`: Unnumbered glossary (`\section*{پیوست. واژه‌نامهٔ تخصصی و راهنمای تفکیک مفاهیم}`), preceded by `\clearpage` in `main.tex`.
- `assets/`: Standalone float files included from `sections/*.tex` (no external image files):
  - `assets/figures/door-timeline.tex` (`fig:doors`, `tabular` timeline) and `assets/figures/horizon.tex` (`fig:horizon`, prose + LaTeX `picture` environment).
  - `assets/tables/bandit-maze-comparison.tex` (`tab:paths`), `assets/tables/algorithm-comparison.tex` (`tab:algorithms`), and `assets/tables/human-comparison.tex` (`tab:human`).
- `bibliography/references.bib`: Curated `biblatex` database (59 peer-reviewed entries; all 59 cited).
- `fonts/`: Bundled `XB-Zar.ttf` (regular weight only) and `lmroman10-{regular,bold,italic,bolditalic}.otf`.
- `sources/` *(gitignored)*: Local directory of 59 source PDFs corresponding 1-to-1 to the entries in `bibliography/references.bib`.
- `build/` *(gitignored)*: Output directory for `main.pdf` and all XeLaTeX/Biber auxiliary files.

## 3. LaTeX Conventions & XeLaTeX Build Commands

### Build Configuration (`.latexmkrc`)
- `$pdf_mode = 5;` (XeLaTeX → `.xdv` → `xdvipdfmx` → `.pdf`)
- `$out_dir = 'build';`
- `@default_files = ('main.tex');`
- `$xelatex = 'xelatex -halt-on-error -file-line-error %O %S';`

### Build Commands
- **Full build** (automatically invokes `xelatex` and `biber` with output in `build/`):
  ```bash
  latexmk
  ```
- **Clean build artifacts**:
  ```bash
  latexmk -c   # remove intermediate files, keep build/main.pdf
  latexmk -C   # remove all outputs in build/ including main.pdf
  ```
- **Manual multi-pass fallback** (if running `xelatex` and `biber` directly):
  ```bash
  xelatex -halt-on-error -file-line-error -output-directory=build main.tex && \
  biber build/main && \
  xelatex -halt-on-error -file-line-error -output-directory=build main.tex && \
  xelatex -halt-on-error -file-line-error -output-directory=build main.tex
  ```

### LaTeX Conventions
- **Include & package order**: Preserve the exact sequence in `main.tex` (`config/metadata` → `\IfFormatAtLeastTF{2026-06-01}{}{\usepackage{array}[=v2.6]}` → `config/packages` → `config/typography` → `config/layout`) and keep `xepersian` last in `config/packages.tex`.
- **Two-column floats**: Body text runs under `\twocolumn`; full-width floats in `assets/` use `figure*` and `table*` (`[t]` or `[tp]`).
- **Tables**: Use `booktabs` (`\toprule`, `\midrule`, `\bottomrule`, `\addlinespace`), `P{width}` (`>{\raggedleft\arraybackslash}p{#1}`) for RTL wrapped columns, and `\displayhead{...}` for bold column headers. Place table footnotes in `\par\smallskip\begin{minipage}{.95\linewidth}\footnotesize ... \end{minipage}` after `\end{tabular}`.
- **Labels & cross-references**: Use `sec:`, `eq:`, `fig:`, `tab:` label prefixes and bind Persian reference nouns with `~` (e.g., `بخش~\ref{sec:epistemic}`, `معادلهٔ~\eqref{eq:pomdp-bellman}`, `شکل~\ref{fig:doors}`, `جدول~\ref{tab:algorithms}`).
- **Callout boxes**: Framed boxes (`کادر ۱`, `کادر ۲`) are non-floating `\begin{center}\fbox{\begin{minipage}{.89\linewidth}\small ... \end{minipage}}\end{center}` blocks referenced manually as `کادر~۱`, `کادر~۲`.
- **Glossary entries (`sections/appendices.tex`)**: Start the first entry in each `\subsection*` with `\par\noindent` and subsequent entries with `\par\smallskip\noindent`; keep `\textbf{Persian Title}\par\penalty10000\noindent{\small\emph{\lr{English Title (ACRONYM)}}}\par\penalty10000\noindent` so headings stay attached to definitions, and mark key contrasts with `\emph{تمایز کلیدی:}`.
- **Output paths**: Do not hardcode `build/` paths inside `.tex` files; `.latexmkrc` routes outputs via `$out_dir = 'build'`.

## 4. Persian Typography & RTL/LTR Requirements

- **Fonts (`config/typography.tex`)**:
  - Persian text and digits use local `fonts/XB-Zar.ttf` (`Path=fonts/,AutoFakeBold=2,AutoFakeSlant=0.2`). Only the regular TTF is bundled; bold and slant are synthesized.
  - Latin text uses `lmroman10-regular.otf` with explicit `BoldFont`, `ItalicFont`, and `BoldItalicFont` (`lmroman10-*.otf`).
  - `\tracinglostchars=2` reports missing glyphs; hyphenation is disabled globally (`\hyphenpenalty=10000`, `\exhyphenpenalty=10000`).
- **Inline LTR wrappers**: Wrap all inline Latin terms, acronyms, model names, and benchmarks in `\lr{...}` (or `\english{...}`). Wrap parenthetical English glosses in `\mbox{...}` (e.g., `\mbox{(\lr{Active Inference, AIF})}`) when needed to keep parentheses from splitting awkwardly in RTL lines.
- **Multi-line LTR blocks**: Use `\begin{latin}...\end{latin}` (as in the `picture` diagram in `assets/figures/horizon.tex` and the non-Persian bibliography in `config/layout.tex`).
- **Citations in prose**: Always cite using `\paperref{key}` (or `\paperref{key1,key2}`), defined as `\lr{\mbox{\cite{#1}}}` so citation numbers render LTR without breaking across lines. Never use bare `\cite{...}` in RTL text.
- **Numbers & decimals**:
  - Wrap Persian decimal numbers in `\decimal{...}` (`\lr{\persianfont #1}`) using the momayyez `٫` (U+066B), e.g., `\decimal{۰٫۵}`, `\decimal{-۰٫۰۲}`, `\decimal{۱۸٫۵۵ \(\pm\) ۴٫۳۲}`.
  - Write standalone Persian integers in prose and tables directly with Persian digits (`۱۰`, `۶۴`, `۵۱۲`); use ASCII digits inside math mode (`10^4`, `\beta=1`, `0.8 - 0.6h`).
- **Math formatting**: Use `\(...\)` for inline math (and `\mbox{\(...\)}` around compact relations like `\mbox{\(\gamma < 1\)}` or `\mbox{\(\beta=1\)}` to avoid line-break/bidi issues), and `\[ ... \]`, `equation`, or `align` for display math.
- **Subsection numbering**: `main.tex` redefines `\thesubsection` using `\texorpdfstring{\lr{\persianfont\thesection.\arabic{subsection}}}{\thesection.\arabic{subsection}}` so section.subsection labels render LTR in Persian digits while keeping plain PDF bookmarks.
- **Persian orthography**: Consistently use ZWNJ (`‌`, U+200C) in prefixes, suffixes, and compounds (`می‌شود`, `نمی‌کند`, `به‌طور`, `ازاین‌رو`, `جست‌وجو`, `برآوردشده`), ezafe hamze (`هٔ`, e.g., `تجربهٔ`, `مسئلهٔ`), Persian punctuation (`،`, `؛`, `؟`, `«...»`), and en-dash (`–`, e.g., `کولبک–لایبلر`, `حالت–مشاهده`).

## 5. Citation & PDF Source Management

- **BibLaTeX setup**: `backend=biber,style=numeric,sorting=none,maxbibnames=99,giveninits=true,isbn=false`—references are numbered in first-citation order.
- **BibTeX schema (`bibliography/references.bib`)**:
  - Use `date` (not `year`), `journaltitle` (not `journal`) for `@article`, `booktitle` for `@inproceedings`, double-braced titles (`title = {{...}}`), en-dash page ranges (`pages = {807--852}`) or `eid`, plus `doi` (and `url` / `eprinttype = {arxiv}`, `eprint` when present).
  - Existing citation key patterns are `Q1-*`–`Q4-*`, `S*`, and author-year keys (`Araya2010`, `Laouar2026`, `nassar2019`, `heald2021`).
  - Keep `bibliography/references.bib` strictly synchronized with in-text `\paperref{...}` calls (no uncited entries, no undefined keys).
- **Bilingual bibliography splitting (`config/layout.tex`)**:
  - `\paperbibliography` checks `\ifkeyword{persian}`: entries tagged with `keywords = {persian}` in `references.bib` render first in RTL under `\section*{منابع}`, while `notkeyword=persian` entries render inside `\begin{latin}\raggedright ...\end{latin}`.
- **Local PDF sources (`sources/`)**:
  - `sources/` is gitignored via `/sources/` in `.gitignore`; never commit or force-add PDFs to git.
  - Keep `sources/` aligned 1-to-1 with `bibliography/references.bib` (currently 59 PDFs matching the 59 cited entries) and do not rename existing PDFs unnecessarily.
  - When verifying claims, formulas, or figures against `sources/`, inspect only targeted pages/sections rather than reading entire source PDFs.

## 6. Project Workflows & Constraints

- **Git hygiene**: `.gitignore` ignores `/sources/`, `/build/`, and LaTeX/Biber intermediates (`*.aux`, `*.bcf`, `*.bbl`, `*.blg`, `*.fls`, `*.fdb_latexmk`, `*.log`, `*.out`, `*.run.xml`, `*.synctex.gz`, `*.xdv`). Only track `.tex`, `.bib`, `fonts/`, and repo config files.
- **Modular editing**: Edit prose in `sections/*.tex`, floats in `assets/figures/*.tex` or `assets/tables/*.tex`, macros/styling in `config/*.tex`, and references in `bibliography/references.bib`; keep `main.tex` focused on assembly.
- **Scholarly & epistemic discipline**:
  - Maintain the manuscript's explicit distinction (`sec:intro`, `sec:volatility`, `sec:adjudication`) between:
    1. **Empirical results** from cited studies (preserving methodological caveats such as literature-quoted baselines vs. matched hardware or potentially overlapping cohorts in `tab:human`),
    2. **Analytical implications** synthesized by this review (e.g., marking the structural lock-in `×512` reversal fragility as an untested analytical implication of static results in `Friston2026`), and
    3. **Proposed future experiments** without new empirical data (`sec:adjudication`).
  - Keep numbers, sample sizes, metrics, and caveats consistent across `sections/abstract.tex`, body `sections/*.tex`, and `assets/tables/*.tex`.
- **Verification workflow**:
  1. Run `latexmk` after editing `.tex` or `.bib` files.
  2. Check `build/main.log` and `build/main.blg` to verify exit code `0`, zero missing glyph warnings (`\tracinglostchars=2`), zero undefined references/citations, zero overfull boxes, zero Biber warnings, and clean pagination around `\clearpage`, `figure*`/`table*`, and `\paperbibliography`.
