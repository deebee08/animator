// Pointer drawing on the animation canvas. Kaleido turns a stroke into lines
// and copies them around the center. The listeners live here so a drag can
// leave the canvas and still use the canvas rectangle for world coordinates.

let stopDrag = null;

function worldPoint(canvas, event) {
  const rect = canvas.getBoundingClientRect();
  if (rect.width === 0 || rect.height === 0) return null;
  return {
    x: ((event.clientX - rect.left) / rect.width - 0.5) * 1000,
    y: ((event.clientY - rect.top) / rect.height - 0.5) * 1000,
  };
}

// Arm or disarm pointer-down on the canvas. `onDown` receives world x, y.
export function setEnabled(enabled, onDown) {
  const canvas = document.getElementById("animation-canvas");
  if (!canvas) return;
  if (canvas.__penListener) {
    canvas.removeEventListener("pointerdown", canvas.__penListener);
    canvas.__penListener = null;
  }
  if (!enabled) return;
  const listener = (event) => {
    if (event.button !== 0) return;
    event.preventDefault();
    const point = worldPoint(canvas, event);
    if (point) onDown(point.x, point.y);
  };
  canvas.addEventListener("pointerdown", listener);
  canvas.__penListener = listener;
}

// Follow the pointer until it is released. `onMove` receives world x, y.
export function listen(onMove, onUp) {
  cancel();
  const canvas = document.getElementById("animation-canvas");
  const move = (event) => {
    if (!canvas) return;
    const point = worldPoint(canvas, event);
    if (point) onMove(point.x, point.y);
  };
  const up = () => {
    cancel();
    onUp();
  };
  stopDrag = () => {
    window.removeEventListener("pointermove", move);
    window.removeEventListener("pointerup", up);
    window.removeEventListener("pointercancel", up);
    stopDrag = null;
  };
  window.addEventListener("pointermove", move);
  window.addEventListener("pointerup", up);
  window.addEventListener("pointercancel", up);
}

export function cancel() {
  if (stopDrag) stopDrag();
}
