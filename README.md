# clean_files

## clean_epub.sh

A Bash script that strips watermarks and risky files out of `.epub` books. Your original is never modified: the cleaned copy is saved as `<name>.clean.epub`.

### What it does

1. Deletes files whose names mention a watermark domain (default: `oceanofpdf.com`), plus extensionless files in the book's root that contain it.
2. Removes watermark paragraphs and links from every `.html`, `.htm` and `.xhtml` page. Any whole paragraph that mentions the domain is removed.
3. Deletes executable and script files that mail providers tend to block, removes `<script>` tags, and drops the deleted files from the book's manifest.
4. Re-zips the book (`mimetype` first and uncompressed), then checks the archive and mimetype.

File types deleted: `js jse exe bat cmd com scr vbs vbe wsf wsh ps1 msi dll jar lnk hta cpl msc pif sh apk`

### Requirements

`bash`, `unzip`, `zip` and `perl`:

```bash
sudo apt install zip unzip perl
```

### Setup

```bash
git clone https://github.com/spiderkitty72/clean_files.git
cd clean_files
chmod +x clean_epub.sh
```

### Usage

```bash
./clean_epub.sh book.epub                      # clean one book
./clean_epub.sh one.epub two.epub              # clean several
./clean_epub.sh -o ~/cleaned *.epub            # write output to a folder
./clean_epub.sh -n book.epub                   # dry run, report only
./clean_epub.sh -r ~/Books                     # every .epub under a folder
./clean_epub.sh -d examplesite.com book.epub   # add a watermark domain
```

| Option | Description |
| --- | --- |
| `-o DIR` | Write cleaned books to `DIR` (created if missing) |
| `-d DOMAIN` | Add a watermark domain (repeatable) |
| `-n` | Dry run: report what would be removed |
| `-r` | Search folders recursively |
| `-p` | Pause before closing (for terminal windows) |
| `-h` | Show help |
| `--install` | Install the desktop launcher and Nemo action (must be the first argument) |

Options go before the file names. Passing a folder without `-r` cleans only the `.epub` files directly inside it. Folder scans skip files already ending in `.clean.epub`.

### Drag and drop (Linux Mint / Cinnamon)

```bash
./clean_epub.sh --install
```

This adds:

- A **Clean EPUB** launcher on your Desktop. Drag `.epub` files onto it.
- A **Clean EPUB** right-click action in Nemo.

If you move or rename the script, run `--install` again from its new location.

### Notes

- An existing `<name>.clean.epub` in the output location is overwritten.
- With `-o`, books that share a file name will overwrite each other.
- If a watermark domain still appears somewhere after cleaning, the script lists up to five of those files.
- The exit status is non-zero if any file fails or is skipped.
