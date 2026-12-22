//! textpen: a code editor in the terminal pane. In a terminal that shows pencere views the editor
//! opens in the pane; in one that speaks the Kitty graphics protocol and does not, the program draws the
//! same page as pictures in the terminal (`pencere-tui`, the `terminal` feature, on by default); where it
//! cannot (`PENCERE_TUI=0`, a terminal it cannot take, a build without the feature), the person's own
//! `$EDITOR` does.
//!
//! The program holds the project and the open files; the page (`src/view/`, in pencere's kit) is the
//! editor, drawn by the terminal, and asks the program for what it needs with the calls of
//! `docs/calls.md`. The page hands the pane to a shell when the person asks: the program lends the
//! terminal to it and shows the page again where it was when the shell ends. What is not saved lives
//! in the program, so it crosses that gap, and a ⌃C or a dropped connection leaves it as a draft for
//! the next run.
//!
//! This file is the entry and nothing more: it reads the command line, makes the state, gives the
//! calls and the topic of `api/` to `serve` (again, when the person asks, if the page did not come
//! back after the shell), and ends with the status a shell gives the program.
//!
//!   api/       everything the page talks to the program about; it knows the page
//!   project/   the project on disk: the tree, git, the search; it knows nothing of the page
//!   state/     what the program holds and remembers: open files, drafts, settings; same
//!   terminal/  the command line, who and where, the pane lent to a shell or the person's editor; same

mod api;
#[cfg(test)]
mod page_changes;
#[cfg(test)]
mod page_compare;
#[cfg(test)]
mod page_pdf;
#[cfg(test)]
mod page_reading;
#[cfg(test)]
mod page_shots;
#[cfg(test)]
mod page_tests;
#[cfg(test)]
mod page_uploads;
mod project;
mod state;
mod terminal;

use std::process::ExitCode;
use std::sync::{Arc, Mutex, PoisonError};

use base64::Engine;
#[cfg(not(feature = "terminal"))]
use pencere::serve;
use pencere::{EndedBy, Icon, IconTheme, NoViewReason, Options, Outcome};
#[cfg(feature = "terminal")]
use pencere_tui::serve;

use state::session::{Focus, Session};
use state::store::Store;
use terminal::command_line::{self, Asked};
use terminal::{handoff, machine};

/// The icons a terminal draws beside the program's name, for a dark and a light background.
const ICONS: [(&[u8], IconTheme); 4] = [
    (
        include_bytes!("../assets/icon-32-dark.png"),
        IconTheme::Dark,
    ),
    (
        include_bytes!("../assets/icon-64-dark.png"),
        IconTheme::Dark,
    ),
    (
        include_bytes!("../assets/icon-32-light.png"),
        IconTheme::Light,
    ),
    (
        include_bytes!("../assets/icon-64-light.png"),
        IconTheme::Light,
    ),
];

/// A PNG as an icon: a `data:` URI, and the size its header says, by which a terminal picks the
/// icon it wants.
fn icon(png: &[u8], theme: IconTheme) -> Icon {
    let mut icon = Icon::new(format!(
        "data:image/png;base64,{}",
        base64::engine::general_purpose::STANDARD.encode(png)
    ));
    icon.mime_type = Some("image/png".to_owned());
    icon.theme = Some(theme);
    // After the signature and the length and name of the `IHDR` chunk, which comes first.
    let number = |at: usize| {
        png.get(at..at + 4)
            .and_then(|bytes| <[u8; 4]>::try_from(bytes).ok())
            .map(u32::from_be_bytes)
    };
    if png.get(12..16) == Some(b"IHDR")
        && let (Some(width), Some(height)) = (number(16), number(20))
    {
        icon.sizes = vec![format!("{width}x{height}")];
    }
    icon
}

/// What `serve` is given: the app, its name and icons, the calls and the topic of `api/`, the hand
/// that lends the pane, and the person's own editor for a terminal that shows no views, whose status
/// goes to `fallen_back`.
fn options(
    session: &Arc<Session>,
    files: &[String],
    fallen_back: &Arc<Mutex<Option<u8>>>,
) -> Options {
    let mut options = Options::new()
        .app(pencere::app!())
        .program("textpen")
        // What a terminal writes above the view.
        .title("Editor")
        .control(session.desk.control());
    // A file the person opens in the terminal while textpen runs is handed to it, to open in a tab
    // (the page subscribes to `pencere.take`). Not by a textpen opened on files, as `$EDITOR` is (a
    // commit message, a file for `crontab -e`): it is a run of its own that ends with its files and
    // is waited for, and a file of another pane does not belong in it.
    if files.is_empty() {
        options = options.takes(&[pencere::TakeKind::File]);
    }
    for (png, theme) in ICONS {
        options = options.icon(icon(png, theme));
    }
    let options = api::serve(options, session);
    let (session, files, status) = (Arc::clone(session), files.to_vec(), Arc::clone(fallen_back));
    options.fallback(move |why| {
        let ended = session
            .desk
            .fallback(why.reason == NoViewReason::NoTty, &files);
        *status.lock().unwrap_or_else(PoisonError::into_inner) = ended;
    })
}

fn main() -> ExitCode {
    let cwd = match std::env::current_dir() {
        Ok(dir) => dir.to_string_lossy().into_owned(),
        Err(why) => {
            eprintln!("textpen: the current directory cannot be read: {why}");
            return ExitCode::from(1);
        }
    };
    let args = std::env::args_os()
        .skip(1)
        .map(|arg| arg.to_string_lossy().into_owned());
    let line = match command_line::read(args, &cwd) {
        Asked::Run(line) => line,
        Asked::Exit(status) => return ExitCode::from(status),
    };
    let program = std::env::args_os().next();
    let comes_back = line.comes_back(program.unwrap_or_else(|| "textpen".into()));
    let passing = line.passing(&cwd, machine::own_job(), &machine::temporary());
    let focus = line.focus.map(|place| Focus {
        path: place.path,
        line: place.line,
        column: place.column,
    });
    let mut session = Session::new(&line.root, &line.files, focus, Store::from_env());
    let control = session.desk.control();
    if passing {
        control.do_not_resume();
        session.leave_the_tabs();
    } else {
        control.resume_with(comes_back);
    }
    let session = Arc::new(session);
    let fallen_back = Arc::new(Mutex::new(None));
    let outcome = loop {
        let outcome = serve(options(&session, &line.files, &fallen_back));
        // The view did not come back after the shell had the pane: the person may try again.
        if let Ok(Outcome::NoView(no_view)) = &outcome
            && session.desk.lent()
            && !matches!(no_view.reason, NoViewReason::Interrupted(_))
            && handoff::try_again(no_view)
        {
            continue;
        }
        break outcome;
    };
    // However it ended: what is not saved is kept as drafts, and the page's state for next time.
    session.ending();
    let status = match outcome {
        // The terminal took the editor down: what it said is the one trace of why, so it is left
        // under the prompt rather than lost with the view.
        Ok(Outcome::Closed(closed)) if closed.by == EndedBy::Error => {
            let words = closed
                .message
                .as_deref()
                .unwrap_or("the terminal gave no reason");
            eprintln!("textpen: the editor stopped: {words}");
            1
        }
        Ok(outcome) => fallen_back
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .unwrap_or_else(|| outcome.shell_status()),
        Err(why) => {
            eprintln!("textpen: {why}");
            1
        }
    };
    ExitCode::from(status)
}
