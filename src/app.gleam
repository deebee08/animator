//// Animator -- an application for program-generated drawings.

import builtins
import data
import drawing
import editor
import errors
import examples
import gleam/float
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import lustre
import lustre/attribute as attr
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/event
import parser
import pen
import render
import shape.{type Path, type Point, Point}

/// Your app's public address, once you've deployed it in Problem 13, such as
/// "https://your-username.github.io/animator/".
pub const public_url = "https://deebee08.github.io/animator/"

/// Set to True if you would like your app's URL included in the course gallery.
pub const include_app_in_gallery = False

/// A link to your video from Problem 14, which anyone with the link can watch.
pub const video_url = ""

/// Set to True if you would like your video included in the course gallery.
pub const include_video_in_gallery = False

// Stroke colour for every path. The canvas background is near-black, so this
// stays with the warm text colour already used in the editor.
const stroke = "#e8d8b0"

// shape_slider is the integer draw receives. The control runs from 0 to 100.
const min_shape = 0
const max_shape = 100

// Speed is a multiple of normal. Negative plays backward, 0 pauses, 1 is
// normal, and 2 is the fastest forward setting.
const min_speed = -2.0
const max_speed = 2.0

// The select value for "create a drawing". A real name can't contain a newline
// because names are stored one per line.
const new_drawing = "\nnew"

// ── Model ──────────────────────────────────────────────────────────────────────

pub type Model {
  Model(
    // The code in the editor.
    source: String,
    // Whether the code editor is shown.
    code_open: Bool,
    output: String,
    // The integer currently passed to draw.
    shape: Int,
    // Playback rate. Negative plays backward, 0 pauses, positive plays forward.
    speed: Float,
    // Stroke colour for every path, as a hex colour such as "#e8d8b0".
    color: String,
    // Named drawings kept in localStorage, and which one is open.
    library: data.Library,
    // The stroke being drawn on the canvas, newest point first. None unless
    // the pointer is down on the kaleidoscope.
    pen: Option(List(Point)),
  )
}

// How a new picture meets the clock. FromStart replays it. KeepTime leaves the
// clock where it is. ShowComplete jumps to the end so every copy is visible.
type Reveal {
  FromStart
  KeepTime
  ShowComplete
}

pub type Msg {
  SetCode(String)
  SetShape(Int)
  SetSpeed(Float)
  SetColor(String)
  SelectDrawing(String)
  OpenExample(String)
  Play
  Pause
  Reset
  // A point of a stroke, in world coordinates, while Kaleido is open.
  PenDown(Float, Float)
  PenMove(Float, Float)
  PenUp

  // Layout controls
  ToggleCode
}

// ── Init ───────────────────────────────────────────────────────────────────────

pub fn init(_flags: Nil) -> #(Model, Effect(Msg)) {
  let library = data.load()
  let source = data.open_source(library)
  let drawing = library.open == "kaleidoscope"
  let #(output, drawn) = case run_source(0, source) {
    Ok(paths) -> #("", show_drawing(paths, stroke, FromStart, drawing))
    Error(msg) -> #(msg, clear_drawing(drawing))
  }
  #(
    Model(
      source: source,
      code_open: True,
      output: output,
      shape: 0,
      speed: 1.0,
      color: stroke,
      library: library,
      pen: None,
    ),
    effect.batch([
      editor.mount(source, SetCode),
      effect.from(fn(_dispatch) { data.save(library) }),
      drawn,
    ]),
  )
}

// Parse and evaluate a draw function at the given shape-slider value, returning
// the rendered paths on success, or a human-readable message on failure.
fn run_source(shape_slider: Int, source: String) -> Result(List(Path), String) {
  case parser.parse_program(source, builtins.global_frame()) {
    Error(msg) -> Error(msg)
    Ok(program) ->
      drawing.try_draw(shape_slider, program)
      // Convert Error(EvalError) to Error(String) with a useful error message.
      |> result.map_error(errors.error_message)
  }
}

// ── Update ─────────────────────────────────────────────────────────────────────

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case msg {
    ToggleCode -> #(Model(..model, code_open: !model.code_open), effect.none())

    // After each keystroke, save the text into the open drawing and evaluate it.
    // A success replays from the start. A failure shows the message and clears
    // the canvas, so the picture always matches the code.
    SetCode(text) -> {
      let #(next, drawn) =
        present(
          Model(..model, pen: None),
          text,
          data.store_open_source(model.library, text),
          FromStart,
        )
      #(next, effect.batch([pen.cancel(), drawn]))
    }

    // A new shape value redraws at the current moment. The clock keeps running,
    // so a finished drawing updates in place instead of replaying.
    SetShape(value) -> {
      let value = clamp_shape(value)
      let model = Model(..model, shape: value)
      // More copies make a longer drawing. On the kaleidoscope, show the whole
      // mandala; other drawings keep the clock so a finished picture updates
      // in place.
      let reveal = case drawing_open(model) {
        True -> ShowComplete
        False -> KeepTime
      }
      case run_source(value, displayed_source(model)) {
        Ok(paths) -> #(
          Model(..model, output: ""),
          show_drawing(paths, model.color, reveal, drawing_open(model)),
        )
        Error(msg) -> #(
          Model(..model, output: msg),
          clear_drawing(drawing_open(model)),
        )
      }
    }

    // Changing speed never restarts the drawing. A finished drawing stays
    // finished until the code changes, which resets the clock.
    SetSpeed(rate) -> {
      let rate = clamp_speed(rate)
      #(
        Model(..model, speed: rate),
        effect.from(fn(_dispatch) { render.set_speed(rate) }),
      )
    }

    // Colour only changes the stroke. The clock keeps running.
    SetColor(color) -> {
      let model = Model(..model, color: color)
      case run_source(model.shape, displayed_source(model)) {
        Ok(paths) -> #(
          Model(..model, output: ""),
          show_drawing(paths, color, KeepTime, drawing_open(model)),
        )
        Error(_) -> #(model, effect.none())
      }
    }

    // Play moves forward at normal speed from wherever the clock is. Pause
    // holds the clock. Reset jumps back to the start without changing speed.
    Play -> set_playback(model, 1.0)
    Pause -> set_playback(model, 0.0)
    Reset -> #(model, effect.from(fn(_dispatch) { render.reset_clock() }))

    // Drawing is only for the kaleidoscope. A stroke is mirrored and copied
    // around the center, then written into sketch() when the pointer goes up.
    PenDown(x, y) ->
      case drawing_open(model) {
        False -> #(model, effect.none())
        True -> #(
          Model(..model, pen: Some([Point(clamp_world(x), clamp_world(y))])),
          pen.listen(PenMove, PenUp),
        )
      }

    PenMove(x, y) ->
      case model.pen {
        None -> #(model, effect.none())
        Some(points) ->
          case list.length(points) >= 50 {
            True -> #(model, effect.none())
            False -> {
              let x = clamp_world(x)
              let y = clamp_world(y)
              case far_enough(points, x, y) {
                False -> #(model, effect.none())
                True -> {
                  let points = [Point(x, y), ..points]
                  let model = Model(..model, pen: Some(points))
                  case run_source(model.shape, displayed_source(model)) {
                    Ok(paths) -> #(
                      Model(..model, output: ""),
                      show_drawing(paths, model.color, KeepTime, True),
                    )
                    Error(_) -> #(model, effect.none())
                  }
                }
              }
            }
          }
      }

    PenUp ->
      case model.pen {
        None -> #(model, effect.none())
        Some(points) -> {
          let model = Model(..model, pen: None)
          case stroke_code(points, 0, 6) {
            "" -> #(model, effect.none())
            code -> {
              let source = commit_stroke(model.source, code)
              let #(next, drawn) =
                present(
                  model,
                  source,
                  data.store_open_source(model.library, source),
                  ShowComplete,
                )
              #(next, effect.batch([editor.set_text(source), drawn]))
            }
          }
        }
      }

    SelectDrawing(value) ->
      case value == new_drawing {
        True ->
          case data.add(model.library, data.prompt_drawing_name(), "") {
            Error(_) -> #(model, effect.none())
            Ok(library) -> open_drawing(model, library)
          }
        False ->
          case data.select(model.library, value) {
            Error(_) -> #(model, effect.none())
            Ok(library) -> open_drawing(model, library)
          }
      }

    // A preset loads that drawing's built-in program, then replays it. This
    // replaces an older saved copy of the same name, so the line slider works.
    OpenExample(name) ->
      case list.find(examples.all, fn(pair) { pair.0 == name }) {
        Error(_) -> #(model, effect.none())
        Ok(#(_name, source)) ->
          open_drawing(model, data.install(model.library, name, source))
      }
  }
}

fn set_playback(model: Model, rate: Float) -> #(Model, Effect(Msg)) {
  #(
    Model(..model, speed: rate),
    effect.from(fn(_dispatch) { render.set_speed(rate) }),
  )
}

fn present(
  model: Model,
  source: String,
  library: data.Library,
  reveal: Reveal,
) -> #(Model, Effect(Msg)) {
  let model = Model(..model, source: source, library: library)
  let drawing = drawing_open(model)
  case run_source(model.shape, source) {
    Ok(paths) -> #(
      Model(..model, output: ""),
      effect.batch([
        save_library(library),
        show_drawing(paths, model.color, reveal, drawing),
      ]),
    )
    Error(msg) -> #(
      Model(..model, output: msg),
      effect.batch([save_library(library), clear_drawing(drawing)]),
    )
  }
}

fn open_drawing(model: Model, library: data.Library) -> #(Model, Effect(Msg)) {
  let source = data.open_source(library)
  let #(next, drawn) =
    present(Model(..model, pen: None), source, library, FromStart)
  #(next, effect.batch([pen.cancel(), editor.mount(source, SetCode), drawn]))
}

fn save_library(library: data.Library) -> Effect(Msg) {
  effect.from(fn(_dispatch) { data.save(library) })
}

fn show_drawing(
  paths: List(Path),
  color: String,
  reveal: Reveal,
  drawing: Bool,
) -> Effect(Msg) {
  let rendered = list.map(paths, fn(path) { render.render_path(path, color) })
  effect.before_paint(fn(dispatch, _root) {
    pen.set_enabled(drawing, fn(x, y) { dispatch(PenDown(x, y)) })
    case reveal {
      FromStart -> render.reset_clock()
      KeepTime -> Nil
      ShowComplete -> Nil
    }
    render.set_drawing(rendered)
    case reveal {
      ShowComplete -> render.finish_clock()
      _ -> Nil
    }
  })
}

fn clear_drawing(drawing: Bool) -> Effect(Msg) {
  effect.before_paint(fn(dispatch, _root) {
    pen.set_enabled(drawing, fn(x, y) { dispatch(PenDown(x, y)) })
    render.reset_clock()
    render.set_drawing([])
  })
}

fn drawing_open(model: Model) -> Bool {
  model.library.open == "kaleidoscope"
}

// While a stroke is in progress, pretend its lines are already in sketch() so
// the mandala updates under the pointer. Times are instant until the pointer
// goes up, when the saved stroke is given a short window and the copies play
// one after another.
fn displayed_source(model: Model) -> String {
  case model.pen {
    None -> model.source
    Some(points) ->
      case stroke_code(points, 0, 0) {
        "" -> model.source
        code -> commit_stroke(model.source, code)
      }
  }
}

fn far_enough(points: List(Point), x: Float, y: Float) -> Bool {
  case points {
    [] -> True
    [point, ..] -> {
      let dx = point.x -. x
      let dy = point.y -. y
      dx *. dx +. dy *. dy >=. 100.0
    }
  }
}

fn clamp_world(n: Float) -> Float {
  case n <. -500.0 {
    True -> -500.0
    False ->
      case n >. 500.0 {
        True -> 500.0
        False -> n
      }
  }
}

// Newest point first. A stroke shorter than two distinct points adds nothing.
fn stroke_code(points: List(Point), start: Int, end: Int) -> String {
  stroke_segments(list.reverse(points), start, end)
}

fn stroke_segments(points: List(Point), start: Int, end: Int) -> String {
  case points {
    [a, b, ..rest] -> {
      let ax = float.round(a.x)
      let ay = float.round(a.y)
      let bx = float.round(b.x)
      let by = float.round(b.y)
      case ax == bx && ay == by {
        True -> stroke_segments([b, ..rest], start, end)
        False ->
          "    Path(Line(Point("
          <> int.to_string(ax)
          <> ", "
          <> int.to_string(ay)
          <> "), Point("
          <> int.to_string(bx)
          <> ", "
          <> int.to_string(by)
          <> ")), "
          <> int.to_string(start)
          <> ", "
          <> int.to_string(end)
          <> ", 3),\n"
          <> stroke_segments([b, ..rest], start, end)
      }
    }
    _ -> ""
  }
}

// Rebuild the kaleidoscope program with the stroke added to sketch(). Lines
// already saved are kept. The draw function stays the one the Kaleido button
// loads, so an older saved copy still accepts a new stroke.
fn commit_stroke(source: String, code: String) -> String {
  kaleido_program(saved_strokes(source) <> code)
}

fn saved_strokes(source: String) -> String {
  source
  |> string.split("\n")
  |> list.filter(fn(line) { string.starts_with(line, "    Path(Line(Point(") })
  |> list.map(fn(line) { line <> "\n" })
  |> string.concat
}

fn kaleido_program(strokes: String) -> String {
  "fn draw(shape_slider: Int) -> List(Path) {
  let copies = 1 + shape_slider / 8
  kaleidoscope(sketch(), copies)
}

fn sketch() -> List(Path) {
  [
"
  <> strokes
  <> "  ]
}
"
}

fn clamp_shape(value: Int) -> Int {
  case value < min_shape {
    True -> min_shape
    False ->
      case value > max_shape {
        True -> max_shape
        False -> value
      }
  }
}

fn parse_shape(text: String) -> Int {
  case int.parse(text) {
    Ok(value) -> clamp_shape(value)
    Error(_) -> 0
  }
}

fn clamp_speed(rate: Float) -> Float {
  case rate <. min_speed {
    True -> min_speed
    False ->
      case rate >. max_speed {
        True -> max_speed
        False -> rate
      }
  }
}

fn parse_speed(text: String) -> Float {
  // float.parse only accepts a decimal point, but a range input reports whole
  // numbers as "0" and "3".
  let text = case string.contains(text, ".") {
    True -> text
    False -> text <> ".0"
  }
  case float.parse(text) {
    Ok(rate) -> clamp_speed(rate)
    Error(_) -> 1.0
  }
}

// One decimal place, so 1 stays "1.0" and a drag to 0 reads "0.0".
fn speed_text(rate: Float) -> String {
  let tenths = float.round(float.absolute_value(rate) *. 10.0)
  let whole = tenths / 10
  let frac = tenths % 10
  let digits = int.to_string(whole) <> "." <> int.to_string(frac)
  case rate <. 0.0 {
    True -> "-" <> digits
    False -> digits
  }
}

fn speed_label(rate: Float) -> String {
  case rate <. 0.0 {
    True -> speed_text(rate) <> "× reverse"
    False ->
      case rate >. 0.0 {
        True -> speed_text(rate) <> "×"
        False -> "paused"
      }
  }
}

// ── View ──────────────────────────────────────────────────────────────────
//
// Two side-by-side panes: the code editor on the left and its rendered output on
// the right. The code column can be hidden to expand the right pane.

pub fn view(model: Model) -> Element(Msg) {
  let app_class = case model.code_open {
    True -> "app"
    False -> "app code-hidden"
  }
  // The code column still exists even when hidden (CSS collapses it) so the
  // mounted CodeMirror editor keeps its state across show/hide.
  html.div([attr.class(app_class)], [
    html.div([attr.class("code-col")], [
      editor.view_panel(ToggleCode),
    ]),
    view_anim(model),
  ])
}

fn view_anim(model: Model) -> Element(Msg) {
  let canvas_class = case drawing_open(model) {
    True -> "canvas drawable"
    False -> "canvas"
  }
  html.div([attr.class("canvas-area")], [
    view_reveal_code(model),
    html.canvas([attr.id("animation-canvas"), attr.class(canvas_class)]),
    view_draw_hint(model),
    view_error(model),
    view_controls(model),
  ])
}

fn view_draw_hint(model: Model) -> Element(Msg) {
  case drawing_open(model) {
    False -> element.none()
    True ->
      html.p([attr.class("draw-hint")], [
        html.text(
          "Draw on the canvas. Your stroke is mirrored and copied around the center.",
        ),
      ])
  }
}

fn view_controls(model: Model) -> Element(Msg) {
  html.div([attr.class("playback")], [
    view_presets(model),
    view_transport(model),
    view_drawings(model),
    slider_row(
      "Lines",
      "shape-slider",
      "shape-slider",
      "0",
      "100",
      "1",
      int.to_string(model.shape),
      int.to_string(model.shape),
      fn(text) { SetShape(parse_shape(text)) },
    ),
    slider_row(
      "Speed",
      "speed-slider",
      "speed-slider",
      "-2",
      "2",
      "0.1",
      speed_text(model.speed),
      speed_label(model.speed),
      fn(text) { SetSpeed(parse_speed(text)) },
    ),
  ])
}

fn view_presets(model: Model) -> Element(Msg) {
  html.div(
    [attr.class("playback-row button-row")],
    list.map(
      [
        #("fan", "Fan"),
        #("square_spiral", "Spiral"),
        #("string_art", "Strings"),
        #("tree", "Tree"),
        #("kaleidoscope", "Kaleido"),
      ],
      fn(preset) {
        let #(name, label) = preset
        let class = case model.library.open == name {
          True -> "text-btn active"
          False -> "text-btn"
        }
        html.button(
          [attr.class(class), event.on_click(OpenExample(name))],
          [html.text(label)],
        )
      },
    ),
  )
}

fn view_transport(model: Model) -> Element(Msg) {
  html.div([attr.class("playback-row button-row")], [
    html.button([attr.class("text-btn"), event.on_click(Play)], [html.text("Play")]),
    html.button([attr.class("text-btn"), event.on_click(Pause)], [
      html.text("Pause"),
    ]),
    html.button([attr.class("text-btn"), event.on_click(Reset)], [
      html.text("Reset"),
    ]),
    html.label([attr.class("color-control")], [
      html.span([], [html.text("Color")]),
      html.input([
        attr.class("color-input"),
        attr.type_("color"),
        attr.value(model.color),
        event.on_input(SetColor),
      ]),
    ]),
  ])
}

fn view_drawings(model: Model) -> Element(Msg) {
  let options =
    list.append(
      list.map(model.library.drawings, fn(drawing) {
        html.option(
          [
            attr.value(drawing.name),
            attr.selected(drawing.name == model.library.open),
          ],
          drawing.name,
        )
      }),
      [html.option([attr.value(new_drawing)], "New drawing…")],
    )
  html.label([attr.class("playback-row")], [
    html.span([attr.class("playback-label")], [html.text("Drawing")]),
    html.select(
      [
        attr.class("drawing-select"),
        attr.attribute("data-test-id", "drawing-select"),
        attr.value(model.library.open),
        event.on_change(SelectDrawing),
      ],
      options,
    ),
  ])
}

fn slider_row(
  name: String,
  id: String,
  test_id: String,
  min: String,
  max: String,
  step: String,
  value: String,
  readout: String,
  on_input: fn(String) -> Msg,
) -> Element(Msg) {
  html.label([attr.class("playback-row")], [
    html.span([attr.class("playback-label")], [html.text(name)]),
    html.input([
      attr.id(id),
      attr.attribute("data-test-id", test_id),
      attr.class(id),
      attr.type_("range"),
      attr.min(min),
      attr.max(max),
      attr.step(step),
      attr.value(value),
      event.on_input(on_input),
    ]),
    html.span([attr.class("playback-readout")], [html.text(readout)]),
  ])
}

// The canvas stays mounted even while this is showing, so the animation loop
// still has an element to draw on once the code is fixed.
fn view_error(model: Model) -> Element(Msg) {
  case model.output {
    "" -> element.none()
    message ->
      html.pre([attr.class("output error")], [html.text(message)])
  }
}

// The button that brings the code column back, overlaid on the top-left of the
// right pane. Nothing is rendered while the column is already showing (its own
// header holds the button that hides it).
fn view_reveal_code(model: Model) -> Element(Msg) {
  case model.code_open {
    True -> element.none()
    False ->
      html.button(
        [
          attr.class("icon-btn reveal-code"),
          attr.attribute("title", "Show code"),
          event.on_click(ToggleCode),
        ],
        [html.text("⟩")],
      )
  }
}

// ── Main ───────────────────────────────────────────────────────────────────────

pub fn main() -> Nil {
  let app = lustre.application(init, update, view)
  let assert Ok(_) = lustre.start(app, "#app", Nil)
  Nil
}
