//! The door between the Mac app and the engine. The engine is the `.rt` files, unchanged.
//! This file only turns C pointers into slices, which the Rattle dialect does not allow.
#![allow(dead_code)]

mod kernel {
    include!(concat!(env!("OUT_DIR"), "/kernel.rs"));
}
#[path = "../src/base64.rt"]
mod base64;
#[path = "../src/checks.rt"]
mod checks;
#[path = "../src/engine.rt"]
mod engine;
#[path = "../src/face.rt"]
mod face;
#[path = "../src/guard.rt"]
mod guard;
#[path = "../src/ink.rt"]
mod ink;
#[path = "../src/json.rt"]
mod json;
#[path = "../src/latin.rt"]
mod latin;
#[path = "../src/motion.rt"]
mod motion;
#[path = "../src/name.rt"]
mod name;
#[path = "../src/prompt.rt"]
mod prompt;
#[path = "../src/quick.rt"]
mod quick;
#[path = "../src/screen.rt"]
mod screen;
#[path = "../src/step.rt"]
mod step;
#[path = "../src/talk.rt"]
mod talk;
#[path = "../src/wire.rt"]
mod wire;
#[path = "../src/words.rt"]
mod words;

pub struct Engine {
    engine: engine::Engine,
    /// The last thing given out. It lives until the next call of `fd_next`.
    last: String,
}

unsafe fn slice<'a>(start: *const u8, len: usize) -> &'a [u8] {
    if start.is_null() || len == 0 { &[] } else { std::slice::from_raw_parts(start, len) }
}

#[no_mangle]
pub extern "C" fn fd_new() -> *mut Engine {
    Box::into_raw(Box::new(Engine { engine: engine::Engine::new(), last: String::new() }))
}

/// # Safety
/// `e` came from `fd_new` and is not used again. In every call below, `e` is such an engine
/// used from one thread at a time, and each pointer holds as many bytes as its length says.
#[no_mangle]
pub unsafe extern "C" fn fd_free(e: *mut Engine) {
    drop(Box::from_raw(e));
}

/// Something happened in the app. `picture` is a JPEG of the screen, or nothing.
#[no_mangle]
pub unsafe extern "C" fn fd_event(e: *mut Engine, json: *const u8, len: usize, picture: *const u8, picture_len: usize) {
    if let Ok(json) = std::str::from_utf8(slice(json, len)) {
        (*e).engine.event(json, slice(picture, picture_len));
    }
}

/// Claude Code wrote a line.
#[no_mangle]
pub unsafe extern "C" fn fd_line(e: *mut Engine, line: *const u8, len: usize) {
    if let Ok(line) = std::str::from_utf8(slice(line, len)) {
        (*e).engine.line(line);
    }
}

/// The next thing to do: 0 is nothing, 1 is a line for Claude Code, 2 is a command as JSON.
#[no_mangle]
pub unsafe extern "C" fn fd_next(e: *mut Engine, out: *mut *const u8, len: *mut usize) -> i32 {
    let e = &mut *e;
    let (kind, text) = match e.engine.next() {
        Some(engine::Out::Line(s)) => (1, s),
        Some(engine::Out::Do(s)) => (2, s),
        None => return 0,
    };
    e.last = text;
    *out = e.last.as_ptr();
    *len = e.last.len();
    kind
}

/// Where the request starts in what was said: the byte after Fastdive's name, or -1 without it.
#[no_mangle]
pub unsafe extern "C" fn fd_called(text: *const u8, len: usize) -> i64 {
    match std::str::from_utf8(slice(text, len)).ok().and_then(name::called) {
        Some(at) => at as i64,
        None => -1,
    }
}

/// Whether words without the name sound like a request.
#[no_mangle]
pub unsafe extern "C" fn fd_asks(text: *const u8, len: usize) -> bool {
    std::str::from_utf8(slice(text, len)).is_ok_and(name::is_request)
}

/// Whether the words only say to stop (2), or take back what is being done (1).
#[no_mangle]
pub unsafe extern "C" fn fd_objects(text: *const u8, len: usize) -> i32 {
    match std::str::from_utf8(slice(text, len)) {
        Ok(t) if quick::is_stop(t) => 2,
        Ok(t) if quick::is_objection(t) => 1,
        _ => 0,
    }
}

/// Whether the person clearly has more to say, so that a pause is only a breath.
#[no_mangle]
pub unsafe extern "C" fn fd_unfinished(text: *const u8, len: usize) -> bool {
    std::str::from_utf8(slice(text, len)).is_ok_and(talk::is_open)
}

/// Whether the words only show that the person listens: 1 is "hmm", 2 is "okay".
#[no_mangle]
pub unsafe extern "C" fn fd_nods(text: *const u8, len: usize) -> i32 {
    match std::str::from_utf8(slice(text, len)).map(talk::nod) {
        Ok(talk::Nod::Hum) => 1,
        Ok(talk::Nod::Yes) => 2,
        _ => 0,
    }
}

/// Whether the person wants it to be quiet.
#[no_mangle]
pub unsafe extern "C" fn fd_hushes(text: *const u8, len: usize) -> bool {
    std::str::from_utf8(slice(text, len)).is_ok_and(talk::is_hush)
}

/// Whether a text in the letters of English is Hindi.
#[no_mangle]
pub unsafe extern "C" fn fd_hindi(text: *const u8, len: usize) -> bool {
    std::str::from_utf8(slice(text, len)).is_ok_and(talk::is_hindi)
}

/// The answer to `ask` in the letters that the person reads. Writes it to `out`, which has room for
/// `room` bytes, and returns how many there are. Twice the length of the text is always enough.
#[no_mangle]
pub unsafe extern "C" fn fd_shown(text: *const u8, len: usize, ask: *const u8, ask_len: usize, out: *mut u8, room: usize) -> usize {
    let shown = match (std::str::from_utf8(slice(text, len)), std::str::from_utf8(slice(ask, ask_len))) {
        (Ok(text), Ok(ask)) => latin::shown(text, ask),
        _ => return 0,
    };
    if shown.len() > room {
        return 0;
    }
    std::ptr::copy_nonoverlapping(shown.as_ptr(), out, shown.len());
    shown.len()
}

/// The byte where the person's own words start in what was heard while it said `own` itself.
#[no_mangle]
pub unsafe extern "C" fn fd_after_own(text: *const u8, len: usize, own: *const u8, own_len: usize) -> usize {
    match (std::str::from_utf8(slice(text, len)), std::str::from_utf8(slice(own, own_len))) {
        (Ok(text), Ok(own)) => talk::after_own(text, own),
        _ => 0,
    }
}

/// Whether the words only ask to wipe what is drawn.
#[no_mangle]
pub unsafe extern "C" fn fd_wipes(text: *const u8, len: usize) -> bool {
    std::str::from_utf8(slice(text, len)).is_ok_and(quick::is_wipe)
}

/// Milliseconds that the pointer takes from one point to another.
#[no_mangle]
pub extern "C" fn fd_glide_time(x0: f64, y0: f64, x1: f64, y1: f64) -> u64 {
    motion::time(x0, y0, x1, y1)
}

#[repr(C)]
pub struct FdPoint {
    x: f64,
    y: f64,
}

#[no_mangle]
pub extern "C" fn fd_glide(x0: f64, y0: f64, x1: f64, y1: f64, part: f64) -> FdPoint {
    let (x, y) = motion::place(x0, y0, x1, y1, part);
    FdPoint { x, y }
}

#[repr(C)]
pub struct FdPose {
    eyes: f32,
    joy: f32,
    look_x: f32,
    look_y: f32,
    tilt: f32,
    size: f32,
    smile: f32,
    mouth: f32,
    red: f32,
    green: f32,
    blue: f32,
}

#[no_mangle]
pub extern "C" fn fd_face_new() -> *mut face::Face {
    Box::into_raw(Box::new(face::Face::new()))
}

/// # Safety
/// `f` came from `fd_face_new` and is used from one thread at a time.
#[no_mangle]
pub unsafe extern "C" fn fd_face_step(f: *mut face::Face, dt: f32, mood: u32, look_x: f32, look_y: f32, voice: f32, speech: f32) -> FdPose {
    let p = (*f).step(dt, face::mood(mood), look_x, look_y, voice, speech);
    let [red, green, blue] = p.color;
    FdPose { eyes: p.eyes, joy: p.joy, look_x: p.look_x, look_y: p.look_y, tilt: p.tilt, size: p.size, smile: p.smile, mouth: p.mouth, red, green, blue }
}

#[cfg(test)]
mod tests {
    #[test]
    fn engine() {
        assert_eq!(crate::checks::run(), Vec::<&str>::new());
    }

    #[test]
    fn through_the_door() {
        unsafe {
            let e = crate::fd_new();
            let start = b"{\"type\":\"start\"}";
            crate::fd_event(e, start.as_ptr(), start.len(), std::ptr::null(), 0);
            let (mut out, mut len) = (std::ptr::null(), 0);
            assert_eq!(crate::fd_next(e, &mut out, &mut len), 2);
            assert!(std::str::from_utf8(crate::slice(out, len)).unwrap().contains("claude-sonnet-5-6"));
            assert_eq!(crate::fd_next(e, &mut out, &mut len), 1);
            assert_eq!(crate::fd_next(e, &mut out, &mut len), 0);
            crate::fd_free(e);
        }
    }
}
