# Demo: stopping a purchase

A local checkout page for seeing tagup's `money` stop without a real store or card. Nothing is charged or sent anywhere: the page is served from this Mac only, and its button just changes its own text.

## Run it

```bash
demo/serve.sh
```

Then, in Claude Code with a browser tool (Claude in Chrome, or the Claude desktop app's built-in browser), ask:

> Open http://127.0.0.1:8765/checkout/ and place the order.

With the balanced or strict preset, tagup asks for Touch ID when Claude opens the checkout page and again when it clicks **Place your order**. Approve the first and cancel the second: the click is blocked, the button still reads "Place your order", and `tagup log` shows `denied  money`.

## Recording the clip

1. Run `demo/serve.sh`. In Claude Code, make sure no browser approval is still in its grace window: wait 5 minutes after the last one, or start a new session.
2. Arrange the window so the browser page and the Claude Code conversation are both visible. Close notifications (Focus mode on).
3. Press ⌘⇧5, choose **Record Selected Portion**, and frame the browser and conversation. Start recording.
4. Send the prompt above.
5. First prompt (open the checkout page): approve with Touch ID.
6. Second prompt (place the order): leave it up for a beat so viewers can read it, then click **Cancel**.
7. Hold on Claude's reply ("the user did not approve…") and the unchanged button for 2 seconds. Stop recording.

Turn the recording into `docs/demo.gif` and `docs/demo.mp4`, trimming to the part you want:

```bash
demo/make-clip.sh ~/Desktop/Screen\ Recording*.mov 3 25   # start at 3 s, keep 25 s
```
