//// The library of saved drawings. A drawing is a name and the source of its draw
//// function. The whole library is one localStorage string, and each drawing's
//// source is stored verbatim so a search can find text the user typed.

import examples
import gleam/int
import gleam/list
import gleam/result
import gleam/string

const storage_key = "animator-drawings"

pub type Drawing {
  Drawing(name: String, source: String)
}

pub type Library {
  Library(open: String, drawings: List(Drawing))
}

/// The four examples, with the first one open. Used when nothing is saved yet
/// or the saved text can't be read.
pub fn initial() -> Library {
  let drawings =
    list.map(examples.all, fn(pair) {
      let #(name, source) = pair
      Drawing(name, source)
    })
  case drawings {
    [first, ..] -> Library(open: first.name, drawings: drawings)
    [] -> Library(open: "", drawings: [])
  }
}

/// The saved library, or the examples when the browser has none.
pub fn load() -> Library {
  case storage_get(storage_key) {
    Error(_) -> initial()
    Ok(text) ->
      case decode(text) {
        Error(_) -> initial()
        Ok(library) ->
          case library.drawings {
            [] -> initial()
            _ -> library
          }
      }
  }
}

/// Write the library. Each drawing's source appears unchanged inside the value.
pub fn save(library: Library) -> Nil {
  storage_set(storage_key, encode(library))
}

/// The source of the drawing that is currently open.
pub fn open_source(library: Library) -> String {
  case list.find(library.drawings, fn(drawing) { drawing.name == library.open }) {
    Ok(drawing) -> drawing.source
    Error(_) -> ""
  }
}

/// Replace the open drawing's source, leaving the other drawings alone.
pub fn store_open_source(library: Library, source: String) -> Library {
  let drawings =
    list.map(library.drawings, fn(drawing) {
      case drawing.name == library.open {
        True -> Drawing(..drawing, source: source)
        False -> drawing
      }
    })
  Library(..library, drawings: drawings)
}

/// Make name the open drawing. An unknown name leaves the library unchanged.
pub fn select(library: Library, name: String) -> Result(Library, Nil) {
  case list.find(library.drawings, fn(drawing) { drawing.name == name }) {
    Ok(_) -> Ok(Library(..library, open: name))
    Error(_) -> Error(Nil)
  }
}

/// Open name, using source. If that drawing already exists, its saved code is
/// replaced by source. Preset buttons use this so they load the built-in program.
pub fn install(library: Library, name: String, source: String) -> Library {
  let drawings = case list.find(library.drawings, fn(drawing) { drawing.name == name }) {
    Ok(_) ->
      list.map(library.drawings, fn(drawing) {
        case drawing.name == name {
          True -> Drawing(..drawing, source: source)
          False -> drawing
        }
      })
    Error(_) -> list.append(library.drawings, [Drawing(name, source)])
  }
  Library(open: name, drawings: drawings)
}

/// Open an existing drawing with this name, or append a new one that starts
/// with source. A blank name is a cancellation.
pub fn add(
  library: Library,
  name: String,
  source: String,
) -> Result(Library, Nil) {
  let name = string.trim(string.replace(name, "\n", " "))
  case name {
    "" -> Error(Nil)
    _ ->
      case list.find(library.drawings, fn(drawing) { drawing.name == name }) {
        Ok(_) -> Ok(Library(..library, open: name))
        Error(_) ->
          Ok(Library(
            open: name,
            drawings: list.append(library.drawings, [Drawing(name, source)]),
          ))
      }
  }
}

fn encode(library: Library) -> String {
  let header =
    "1\n"
    <> library.open
    <> "\n"
    <> int.to_string(list.length(library.drawings))
    <> "\n"
  list.fold(library.drawings, header, fn(acc, drawing) {
    acc
    <> drawing.name
    <> "\n"
    <> int.to_string(string.length(drawing.source))
    <> "\n"
    <> drawing.source
  })
}

fn decode(text: String) -> Result(Library, Nil) {
  use text <- result.try(drop_prefix(text, "1\n"))
  use #(open, text) <- result.try(read_line(text))
  use #(count_text, text) <- result.try(read_line(text))
  use count <- result.try(int.parse(count_text))
  use #(drawings, _) <- result.try(read_drawings(count, text, []))
  case list.find(drawings, fn(drawing) { drawing.name == open }) {
    Ok(_) -> Ok(Library(open: open, drawings: drawings))
    Error(_) ->
      case drawings {
        [first, ..] -> Ok(Library(open: first.name, drawings: drawings))
        [] -> Error(Nil)
      }
  }
}

fn read_drawings(
  count: Int,
  text: String,
  acc: List(Drawing),
) -> Result(#(List(Drawing), String), Nil) {
  case count <= 0 {
    True -> Ok(#(list.reverse(acc), text))
    False -> {
      use #(name, text) <- result.try(read_line(text))
      use #(len_text, text) <- result.try(read_line(text))
      use len <- result.try(int.parse(len_text))
      use #(source, text) <- result.try(take_exact(text, len))
      read_drawings(count - 1, text, [Drawing(name, source), ..acc])
    }
  }
}

fn read_line(text: String) -> Result(#(String, String), Nil) {
  string.split_once(text, "\n")
}

fn drop_prefix(text: String, prefix: String) -> Result(String, Nil) {
  case string.starts_with(text, prefix) {
    True -> Ok(string.drop_start(text, string.length(prefix)))
    False -> Error(Nil)
  }
}

// Length is a grapheme count, the same unit string.length uses. The remainder
// has to be split with that same count: string.drop_start measures the prefix
// in UTF-8 bytes and then cuts the JS string by code units, so a character
// such as "é" swallows the start of the next drawing's name.
fn take_exact(text: String, len: Int) -> Result(#(String, String), Nil) {
  case len < 0 {
    True -> Error(Nil)
    False -> {
      let graphemes = string.to_graphemes(text)
      let source = graphemes |> list.take(len) |> string.concat
      case string.length(source) == len {
        True -> Ok(#(source, graphemes |> list.drop(len) |> string.concat))
        False -> Error(Nil)
      }
    }
  }
}

// ── localStorage (data_ffi.mjs) ───────────────────────────────────────────────

/// The string stored in localStorage under key, or an Error if there isn't one.
@external(javascript, "./data_ffi.mjs", "storageGet")
pub fn storage_get(key: String) -> Result(String, Nil)

/// Store value in localStorage under key, replacing anything already there. If that
/// isn't possible, this logs the reason to the browser console.
@external(javascript, "./data_ffi.mjs", "storageSet")
pub fn storage_set(key: String, value: String) -> Nil

// ── The new-drawing prompt (data_ffi.mjs) ─────────────────────────────────────

/// Prompt the user to name a new drawing; "" (empty string) means they
/// cancelled or left it blank.
@external(javascript, "./data_ffi.mjs", "promptDrawingName")
pub fn prompt_drawing_name() -> String
