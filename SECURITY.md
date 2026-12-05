# Security policy

TreeDirStats scans filesystem metadata. It does not read file contents or follow descendant reparse points. Explicit export requests create reports in the selected destination; configuration operations write this tool's JSON settings, and the installer updates its managed profile entry and versioned module files.

Human-readable labels escape control characters. Machine-readable records preserve raw names and paths, including unusual characters; treat exported CSV path/name columns as text when opening them in spreadsheet software.

Report a vulnerability through GitHub's **Report a vulnerability** option if it is enabled for this repository. Otherwise, contact the maintainer through an established private channel. If no private channel is available, open an issue requesting one without including vulnerability details, credentials, or private inventories. This document does not imply that private reporting is enabled.

Only the latest published release receives fixes. Avoid putting tokens, personal filesystem inventories, unrelated profile code, or confidential paths in public issues and pull requests.
