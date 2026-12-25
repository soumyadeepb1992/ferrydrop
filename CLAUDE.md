# FerryDrop

Flutter app for sending files directly between nearby devices. Read
`docs/ARCHITECTURE.md` before changing the protocol, and `docs/PLAN.md` for the
current milestone.

The owner publishes everything they make under the name **DeepCraft**. Their
animation plays when the app starts and their logo is in the corner of the main
screens. Both are in `app/assets/deepcraft`. The splash is made from the owner's
video, so do not redraw it.

## Layout

- `packages/ferrydrop_engine`: the transfer engine. Pure Dart. Never import
  Flutter here.
- `app`: the Flutter app, with one folder per feature in `app/lib/src`. State is
  held in Riverpod providers.

## How we work

- The owner cannot install anything on their laptop. Everything must be
  buildable, testable and reviewable through GitHub in a browser.
- One branch and one pull request per milestone.
- Before each pull request, run the commands under "For developers" in the
  README.
- Say plainly in the pull request what was not tested, especially on real
  devices.

## Rules

- The repository is public. Never commit keys, certificates or passwords.
- Treat everything the other device sends as hostile. Pass its file names
  through `safeFileName` or `safeRelativePath`.
- Stream files. Never hold a whole file in memory.
- Add a platform permission only in the change that first needs it.
- Import Material widgets from `package:material_ui/material_ui.dart`.
- The logo source is `app/assets/logo/ferrydrop.svg`. The platform icons
  and the logo in `browser_page.dart` use the same shapes, so change them
  together.
