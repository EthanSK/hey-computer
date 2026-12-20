# Hey Mac walkthrough

Each row of `tour.tsv` supplies a chapter name, heading and spoken line. The renderer uses the line for captions and the site builder uses it for the transcript. The corresponding row of `shots.tsv` chooses two native captures and supplies the on-screen example and hint.

## Rebuild on macOS

1. Run `zsh scripts/test-control-integration.sh` with `HCHAT_COMMAND_SETTINGS_CAPTURE_DIR` set to an empty absolute directory outside the checkout. Use the isolated test profile. Check every PNG named in the shot list for clipping and personal data.
2. Supply one approved narration file per row in a private directory. Name these files `00.mp3`, `01.mp3` and so on. Include a matching text file such as `00.txt` with the exact spoken line for each clip. The renderer checks these against the script before encoding. It has no access to the narrator account.
3. With Xcode, Python 3 and FFmpeg installed, set the three directory variables below to absolute paths. Render the contact sheet and inspect it before encoding the movie. Only the video, poster and two WebVTT tracks belong in `docs`. Use a separate preview directory when testing changes.

```sh
python3 scripts/walkthrough/render.py "$CAPTURES" "$NARRATION" "$SCRATCH" "$SCRATCH/preview" --preview
open "$SCRATCH/proof.png"
python3 scripts/walkthrough/render.py "$CAPTURES" "$NARRATION" "$SCRATCH" docs
python3 scripts/prepare-site.py
python3 scripts/prepare-site.py --check
```

Check playback and seeking on a server that supports byte ranges. Check captions, chapter selection and navigation at desktop and phone widths. Use muted playback when a command listener is nearby.
