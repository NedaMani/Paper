# AGENTS.md

Instructions for AI agents using or adapting this Persian academic LaTeX (`XePersian`) template repository.

## 1. Repository Architecture

The repository pairs reusable LaTeX infrastructure (`main.tex`, `config/`, `fonts/`, `.latexmkrc`, `.gitignore`) with **replaceable example manuscript content** (`config/metadata.tex` values, `sections/`, `assets/`, `bibliography/references.bib`). Replace, rename, or reorganize the example files freely for any discipline, methodology, or paper length.

- `main.tex`: Root `10pt` `a4paper` `article` assembling `config/*`, `paperfrontpage`, `\twocolumn` body (`7mm` `\columnsep`), `\addbibresource{bibliography/references.bib}`, optional appendices, and `\paperbibliography`.
- `config/`: Modular preamble and styling loaded in strict order by `main.tex`:
  - `metadata.tex`: `\PaperTitle`, `\PaperSubtitle`, `\PaperAuthor`, `\PaperSupervisor`, `\AuthorAffiliation`, `\AuthorEmail`, `\SupervisorAffiliation`, `\SupervisorEmail`, and `\PaperKeywords`.
  - `packages.tex`: Loads `geometry`, `amsmath`, `amssymb`, `array`, `booktabs`, `graphicx`, `xcolor`, `biblatex` (`backend=biber,style=numeric,sorting=none`), `hyperref` (`hidelinks`), and `xepersian` (must remain last).
  - `typography.tex`: Font configuration (`XB-Zar.ttf`, `lmroman10-*.otf`), `\tracinglostchars=2`, disabled hyphenation, and `\english`, `\decimal`, `\paperref` macros.
  - `layout.tex`: `\hypersetup`, spacing, custom `\section`/`\subsection` styling, `paperfrontpage`/`\papertitleblock`, table helpers (`P{width}`, `\displayhead`, `\study`), and bilingual bibliography splitting (`\paperbibliography`, `\restorefullpageheight`).
- `sections/`: Modular chapter `.tex` files included via `\input{sections/...}` in `main.tex`.
- `assets/`: Standalone float `.tex` files (`assets/figures/` and `assets/tables/`) included from sections.
- `bibliography/references.bib`: `biblatex` database.
- `fonts/`: Bundled `XB-Zar.ttf` and `lmroman10-{regular,bold,italic,bolditalic}.otf`.
- `sources/` *(optional, gitignored)*: Optional local directory for reference PDFs.
- `build/` *(gitignored)*: Compilation output directory (`main.pdf` and LaTeX/Biber intermediates).

## 2. Customizing the Template for a New Paper

- **Metadata & Cover (`config/metadata.tex`, `config/layout.tex`)**: Populate `\PaperTitle`, `\PaperAuthor`, `\PaperKeywords`, and optional macros. Empty values (`{}`) are automatically hidden via `\ifdefempty` for `\PaperSubtitle`, `\PaperSupervisor`, `\AuthorAffiliation`, `\AuthorEmail`, `\SupervisorAffiliation`, and `\SupervisorEmail`. Edit `\papertitleblock` in `config/layout.tex` if you want to change the cover role labels (currently `دانشجو` and `استاد راهنما`) or front-page layout.
- **Sections & Layout (`main.tex`, `sections/`, `config/packages.tex`, `config/layout.tex`)**: Add, remove, rename, or reorder `\input{sections/...}` calls in `main.tex`. Place the abstract inside `paperfrontpage`, body sections after `\twocolumn` (or remove `\twocolumn` for a single-column paper), and optional appendices before `\paperbibliography` (preceded by `\clearpage` if starting on a new page). Adjust margins in `config/packages.tex` and line/column spacing in `config/layout.tex`.
- **Fonts (`config/typography.tex`, `fonts/`)**: `XB-Zar.ttf` includes only the regular weight, so bold and italic are synthesized via `Path=fonts/,AutoFakeBold=2,AutoFakeSlant=0.2`. When switching to a font family with dedicated bold/italic files, update `\settextfont` and `\setdigitfont` accordingly and update `\setlatintextfont` if changing the Latin typeface.
- **Figures (`assets/figures/`)**: Create pure-LaTeX figures (`tabular`, `picture` inside `\begin{latin}...\end{latin}`) or embed external images via `\includegraphics` (`graphicx` is preloaded). Use `figure*` (`[t]` or `[tp]`) to span two columns, or `figure` for single-column placement.
- **Tables (`assets/tables/`)**: Use `table*` (full width) or `table` (single column) with `booktabs` (`\toprule`, `\midrule`, `\bottomrule`, `\addlinespace`), `P{width}` (`>{\raggedleft\arraybackslash}p{#1}`) for RTL wrapped columns, and `\displayhead{...}` for column headers (plus `\study{...}` for bold study labels if needed). Put table footnotes in `\par\smallskip\begin{minipage}{.95\linewidth}\footnotesize ... \end{minipage}` below `\end{tabular}`.
- **Bibliography (`bibliography/references.bib`, `config/packages.tex`, `config/layout.tex`)**: Replace the example entries in `references.bib`. Tag Persian entries with `keywords = {persian}` so `\paperbibliography` prints them first in RTL under `\section*{منابع}`, followed by non-Persian entries inside `\begin{latin}\raggedright ...\end{latin}`. Pass optional font/spacing overrides via `\paperbibliography[...]` (as in `main.tex`) or adjust `biblatex` style/sorting in `config/packages.tex`.

## 3. LaTeX Conventions & XeLaTeX Build Commands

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

## 4. Persian Typography, RTL/LTR & Math Formatting

- **Inline LTR**: Wrap Latin words, acronyms, and identifiers in `\lr{...}` (or `\english{...}`). Wrap parenthetical Latin glosses in `\mbox{(\lr{...})}` when needed to avoid awkward RTL line splits.
- **Multi-line LTR**: Wrap LTR blocks (diagrams, non-Persian bibliography, multi-line code) in `\begin{latin}...\end{latin}`.
- **Citations in prose**: Always cite using `\paperref{key}` (or `\paperref{key1,key2}`), defined as `\lr{\mbox{\cite{#1}}}` so numeric brackets stay LTR and unbroken. Never use bare `\cite{...}` in RTL text.
- **Numbers & decimals**: Format Persian decimals using momayyez `٫` (`U+066B`) inside `\decimal{...}` (`\lr{\persianfont #1}`, e.g., `\decimal{۰٫۵}`). Write standalone integers in Persian prose/tables with Persian digits (`۱۰`, `۲۵`), and use ASCII digits inside math expressions (`10^3`, `p < 0.05`).
- **Math**: Use `\(...\)` for inline math (wrap compact relations in `\mbox{\(...\)}`, e.g., `\mbox{\(x < 1\)}`, to prevent bidi/line-break splits) and `\[ ... \]`, `equation`, or `align` for display math.
- **Subsection numbering**: `main.tex` redefines `\thesubsection` using `\texorpdfstring{\lr{\persianfont\thesection.\arabic{subsection}}}{\thesection.\arabic{subsection}}` so section.subsection labels render LTR in Persian digits while keeping plain PDF bookmarks.
- **Persian orthography**: Hyphenation is disabled globally (`\hyphenpenalty=10000`, `\exhyphenpenalty=10000`) and `\tracinglostchars=2` flags missing glyphs. Consistently use ZWNJ (`‌`, `U+200C`) in prefixes/suffixes/compounds (`می‌شود`, `نمی‌کند`, `به‌طور`, `ازاین‌رو`, `برنامه‌ریزی`), ezafe hamze (`هٔ`, e.g., `مقالهٔ`, `دادهٔ`), Persian punctuation (`،`, `؛`, `؟`, `«...»`), and en-dash (`–`) in compound pairs.

## 5. Citations, Optional PDF Sources & Academic Integrity

- **BibTeX schema (`bibliography/references.bib`)**: With the default `biblatex` settings, use `date` (not `year`), `journaltitle` (not `journal`) for `@article`, `booktitle` for `@inproceedings`, double-braced `title = {{...}}`, en-dash page ranges (`pages = {10--25}`) or `eid`, and `doi` (`url` / `eprinttype = {arxiv}`, `eprint` when applicable). Keep `.bib` entries synchronized with in-text `\paperref{...}` calls (no undefined keys; prune uncited entries).
- **Optional local PDFs (`sources/`)**: Maintaining local reference PDFs in `sources/` is optional. `/sources/` is gitignored and must never be committed or force-added. When `sources/` PDFs are present, inspect only targeted pages or sections needed to verify specific claims rather than reading entire PDFs indiscriminately.
- **Scholarly & verification standards**:
  - Verify every citation, equation, quantity, and cited detail against primary sources; never fabricate references, data, or metrics.
  - Explicitly separate findings or claims reported by cited works, the manuscript's own analysis or contributions, and unverified hypotheses or proposed future work.
  - Preserve relevant methodological caveats and keep numbers, terminology, and definitions consistent across the abstract, body sections, figures, and tables.

## 6. Verification & Git Hygiene

- **Git hygiene**: `.gitignore` excludes `/sources/`, `/build/`, and LaTeX/Biber intermediates (`*.aux`, `*.bcf`, `*.bbl`, `*.blg`, `*.fls`, `*.fdb_latexmk`, `*.log`, `*.out`, `*.run.xml`, `*.synctex.gz`, `*.xdv`). Track only `.tex`, `.bib`, `fonts/`, documentation, and repository configuration files.
- **Build & PDF validation**:
  1. Run `latexmk` after editing `.tex` or `.bib` files.
  2. Inspect `build/main.log` and `build/main.blg` to confirm exit code `0`, zero missing glyph warnings (`\tracinglostchars=2`), zero undefined references/citations, zero overfull `\hbox`es, zero Biber errors/warnings, and clean pagination around `\clearpage`, two-column floats (`figure*`/`table*`), and `\paperbibliography`.
