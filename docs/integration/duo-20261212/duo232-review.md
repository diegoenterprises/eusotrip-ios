# Duo implementation review

This patch targets the active native working copy. The older remote branch lacks several required views. Apply only against the matching source. Keep the existing native owners and check each hunk.

The changes add independent Home panes, move and swap controls, one-column recovery and direct Home layout. They replace unclear labels across roles. The side preference belongs to the signed-in user and company. Test changes of role, resizing, empty boards, canceled drags, large type, app interruption and restored detail. A pane choice must not grant access to a screen.

Run the model tests and verify the signed-in app. Check playback through the first usable Home screen. The earlier build stalled during layout. This patch is for integration review. No release approval is implied.
