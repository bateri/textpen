//! The state of one textpen program: its project, its open files, what it remembers. The page's own
//! state outlives the page: a page that the terminal starts again finds it here.
//!
//! Plain values in and out: this file knows nothing of the page. What the page is told of it is
//! made from it by api/.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use super::buffers::{self, Buffers};
use super::defaults::{Settings, UiState};
use super::pictures::Pictures;
use super::store::Store;
use super::transfers::Transfers;
use crate::project::tree::Tree;
use crate::terminal::handoff::Desk;
use crate::terminal::machine;

/// Where the command line asked the cursor to go: a file, a line (from 1) and a column (from 1, in
/// code points).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Focus {
    pub path: String,
    pub line: u64,
    pub column: Option<u64>,
}

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

pub struct Session {
    pub project: Arc<Tree>,
    /// Who lends the pane to a shell, and takes it back.
    pub desk: Desk,
    /// The pictures the page draws, held by the terminal for the tabs that show them.
    pub pictures: Pictures,
    /// The files that cross the terminal: the ones the person gives the page, and the ones it saves.
    pub transfers: Transfers,
    buffers: Arc<Mutex<Buffers>>,
    store: Store,
    settings: Mutex<Settings>,
    ui: Mutex<UiState>,
    /// What the command line asked to open; told to the first page only.
    focus: Mutex<Option<Focus>>,
    /// Paths on the command line that could not be opened.
    pub problems: Vec<String>,
    /// The command line named the files, as `$EDITOR` is run: closing the last tab ends textpen, and
    /// the page starts without the sidebar, which `⌘B` brings back for the run alone.
    pub close_quits: bool,
    /// The page's state is kept for the next run.
    keeps: bool,
    /// Whether the program is reached over ssh: the files the person drags to the pane are not on
    /// the machine the program runs on.
    remote: AtomicBool,
}

impl Session {
    /// The session of the project at `root` (absolute), which remembers in `store`. When the command
    /// line named `files` (absolute), they are the tabs in place of the last run's, and `focus`
    /// (absolute) is where the cursor goes.
    pub fn new(root: &str, files: &[String], focus: Option<Focus>, store: Store) -> Self {
        let project = Arc::new(Tree::new(root));
        let buffers = buffers::shared(Arc::clone(&project), &store.state);
        let settings = store.settings();
        let mut ui = store.ui(&project.root);
        let close_quits = !files.is_empty();
        let mut told = None;
        if close_quits {
            let name = |path: &str| project.name(&project.absolute(path));
            ui.tabs = files.iter().map(|path| name(path)).collect();
            ui.active = match &focus {
                Some(focus) => Some(name(&focus.path)),
                None => ui.tabs.first().cloned(),
            };
            told = focus.map(|focus| Focus {
                path: name(&focus.path),
                ..focus
            });
        }
        let desk = Desk::new(&project.root);
        Self {
            pictures: Pictures::new(Arc::new(desk.control())),
            transfers: Transfers::new(Arc::new(desk.control())),
            desk,
            project,
            buffers,
            store,
            settings: Mutex::new(settings),
            ui: Mutex::new(ui),
            focus: Mutex::new(told),
            problems: Vec::new(),
            close_quits,
            keeps: true,
            remote: AtomicBool::new(machine::remote()),
        }
    }

    /// The files the command line named are over with the run (a commit's message): the tabs the
    /// project had open stay as they were for the next one.
    pub fn leave_the_tabs(&mut self) {
        self.keeps = !self.close_quits;
    }

    pub fn remote(&self) -> bool {
        self.remote.load(Ordering::Relaxed)
    }

    /// Makes the program remote or not, for a test of what the page says of it.
    #[cfg(test)]
    pub fn pretend_remote(&self, remote: bool) {
        self.remote.store(remote, Ordering::Relaxed);
    }

    /// The open files, while no other call has them.
    pub fn buffers(&self) -> MutexGuard<'_, Buffers> {
        lock(&self.buffers)
    }

    pub fn settings(&self) -> Settings {
        lock(&self.settings).clone()
    }

    pub fn ui(&self) -> UiState {
        lock(&self.ui).clone()
    }

    /// Where the command line asked the cursor to go, once.
    pub fn take_focus(&self) -> Option<Focus> {
        lock(&self.focus).take()
    }

    /// The page's own state, kept for the next page and the next run.
    pub fn keep(&self, ui: UiState) {
        if self.keeps {
            self.store.save_ui(&self.project.root, &ui);
        }
        *lock(&self.ui) = ui;
    }

    pub fn save_settings(&self, settings: Settings) -> Settings {
        self.store.save_settings(&settings);
        lock(&self.settings).clone_from(&settings);
        settings
    }

    /// The program ends: what is not saved is kept as drafts, and the page's state for next time.
    pub fn ending(&self) {
        self.buffers().flush_drafts();
        self.store.flush();
    }
}
