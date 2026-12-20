---
name: finding-sources
description: Get source code from the internet (PyPI packages, GitHub repos and releases, npm, crates, Apple open source) with exact URLs that work with downloadFile.
---
# Getting source code

Do NOT start with webSearch: it is rate-limited and often blocked, and the pages it finds are not the files. Build the URL from the patterns below, download it with downloadFile (it follows redirects), then unpack with tar or unzip. Check the result before unpacking.

To READ a page (a project page, documentation, a releases or tags list) use readWebPage: it returns the text and a numbered list of the links in that part, so you can take a download link from the list instead of guessing. Long pages come in parts: pass the offset it tells you. It cannot run JavaScript; if it says there is no readable text, use the API and file URLs below, or ask the user for the address.

## Python packages (PyPI)
- Exact files of the latest release: downloadFile https://pypi.org/pypi/NAME/json (save as NAME.json), then
    jq -r '.info.version' NAME.json
    jq -r '.urls[].url' NAME.json
  The line ending in .tar.gz is the source distribution (sdist). A specific version: https://pypi.org/pypi/NAME/VERSION/json
- Shortcut when you know the version (redirects to the right file): https://files.pythonhosted.org/packages/source/N/NAME/NAME-VERSION.tar.gz where N is the first letter of NAME. In the file name, dashes in NAME are usually underscores.
- Unpack: `tar -xzf NAME-VERSION.tar.gz`, then `ls NAME-VERSION`.
- A .whl file is a zip: `unzip NAME.whl -d NAME-wheel`. Prefer the sdist: it has the full source and the build files.
- For the newest unreleased code use the GitHub repository (below). The project's repository link is in the JSON under .info.project_urls.

## GitHub
- Whole repository: gitClone https://github.com/OWNER/REPO (a snapshot without history; optional branch, tag or commit).
- Tag or commit as an archive: https://github.com/OWNER/REPO/archive/refs/tags/TAG.tar.gz or .../archive/COMMIT.tar.gz
- Latest release: downloadFile https://api.github.com/repos/OWNER/REPO/releases/latest, then `jq -r '.tag_name' FILE`.
- One file: https://raw.githubusercontent.com/OWNER/REPO/BRANCH/path/to/file

## Other places
- npm: downloadFile https://registry.npmjs.org/NAME/latest, then `jq -r '.dist.tarball' FILE`, then download that.
- Rust crates: https://static.crates.io/crates/NAME/NAME-VERSION.crate is a .tar.gz: `tar -xzf` it.
- Apple open source (Libc, xnu, dyld, objc4 and others): https://github.com/apple-oss-distributions/PROJECT/archive/refs/tags/TAG.tar.gz with tags like Libc-825.40.1. The tag list: https://api.github.com/repos/apple-oss-distributions/PROJECT/tags
- GNU software: https://ftp.gnu.org/gnu/NAME/NAME-VERSION.tar.gz

## Rules
- Downloads ask the user for approval; wait for the answer.
- If the result says the file looks like an HTML web page, the link was wrong or blocked: fix the URL; do not unpack it.
- Files are saved inside the workspace only, and there is a size limit per download. If a download is refused as too large, tell the user instead of trying many mirrors.
