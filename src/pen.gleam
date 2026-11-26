//// Drawing a stroke on the animation canvas. The page calls these while the
//// kaleidoscope drawing is open.

import lustre/effect.{type Effect}

@external(javascript, "./pen_ffi.mjs", "setEnabled")
pub fn set_enabled(enabled: Bool, on_down: fn(Float, Float) -> Nil) -> Nil

@external(javascript, "./pen_ffi.mjs", "listen")
fn do_listen(on_move: fn(Float, Float) -> Nil, on_up: fn() -> Nil) -> Nil

@external(javascript, "./pen_ffi.mjs", "cancel")
fn do_cancel() -> Nil

/// Follow the pointer until it goes up. `on_move` receives world coordinates.
pub fn listen(
  on_move: fn(Float, Float) -> msg,
  on_up: msg,
) -> Effect(msg) {
  effect.from(fn(dispatch) {
    do_listen(fn(x, y) { dispatch(on_move(x, y)) }, fn() { dispatch(on_up) })
  })
}

/// Drop a drag that is still in progress, without reporting a finished stroke.
pub fn cancel() -> Effect(msg) {
  effect.from(fn(_dispatch) { do_cancel() })
}
