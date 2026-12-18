<img src="./intro.svg" alt="Academic Writing with LaTeX" width="100%">

# Academic Paper in LaTeX

A Persian academic review paper comparing Active Inference
and Reinforcement Learning under uncertainty.

This repository is shared as a practical reference for
academic writing, research organization, and typesetting
with LaTeX.

## Features

- Modular LaTeX structure
- Persian and English typography (RTL/LTR)
- Bibliography and citation management
- Academic figures, tables, and equations
- XeLaTeX compilation

## Quick Start

Clone the repository and run the one-command bootstrap script for your platform:

- **Linux (Ubuntu, Debian, Fedora, Arch) & macOS**:
  ```bash
  git clone https://github.com/NedaMani/Paper.git
  cd Paper
  ./setup.sh
  ```
- **Windows (PowerShell)**:
  ```powershell
  git clone https://github.com/NedaMani/Paper.git
  cd Paper
  .\setup.ps1
  ```

The setup script installs full TeX Live (or MacTeX on macOS), `uv` with the locked Python/Marker environment and models, Node.js LTS with all skills from `skills-lock.json`, and supporting tools (`pandoc`, Poppler, Ghostscript, Inkscape, `chktex`, `latexindent`, `ripgrep`), then runs `scripts/verify_env.py` and `latexmk`.

After setup completes:

- Open your preferred AI agent harness in the repository root.
- Compile the manuscript anytime with `latexmk` (output written to `build/main.pdf`).

## Recommended Setup

For the best AI-assisted academic research and writing experience, the recommended setup is:

- An active subscription to **ChatGPT/Claude/Gemini**.
- A **[Consensus](https://consensus.app/) Pro subscription** for academic literature discovery and evidence-based research.
- An MCP-compatible AI agent with **Consensus MCP** configured and enabled.

This combination allows the AI agent to search scientific literature, evaluate research findings, and assist with academic writing and citation management directly within the project workflow.

These subscriptions are recommended, not mandatory.

## License
The source code and LaTeX configuration are available under the [MIT License](LICENSE).

The LaTeX template, configuration, and supporting tools are available for reuse under the MIT License. However, the manuscript’s original text, research findings, and scholarly contributions remain the intellectual property of the author and are not covered by this license.
