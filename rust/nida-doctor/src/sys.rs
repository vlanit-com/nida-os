//! Доступ к окружению, файлам и внешним командам. Только чтение.
use std::fs;
use std::io::{self, Write};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::process::ExitStatusExt;
use std::path::{Path, PathBuf};
use std::process::{Command, ExitStatus, Stdio};

/// Значение переменной; пустая строка равна отсутствию (как `${VAR:-}`).
pub fn env(name: &str) -> Option<String> {
    std::env::var_os(name)
        .map(|v| v.to_string_lossy().into_owned())
        .filter(|v| !v.is_empty())
}

/// Системный путь. NIDA_DOCTOR_ROOT переносит его в песочницу тестов.
pub fn sys(path: &str) -> String {
    format!("{}{path}", env("NIDA_DOCTOR_ROOT").unwrap_or_default())
}

/// Явное переопределение из окружения или системный путь.
pub fn path_or(var: &str, default: &str) -> String {
    env(var).unwrap_or_else(|| sys(default))
}

pub fn text(b: &[u8]) -> String {
    String::from_utf8_lossy(b).into_owned()
}

pub fn read(path: impl AsRef<Path>) -> String {
    fs::read(path).map(|b| text(&b)).unwrap_or_default()
}

/// Содержимое файла без завершающих переводов строки, как `$(cat f)`.
pub fn cat(path: impl AsRef<Path>) -> String {
    chomp(read(path))
}

pub fn chomp(mut s: String) -> String {
    s.truncate(s.trim_end_matches('\n').len());
    s
}

/// Первое значение `KEY=` в файле.
pub fn conf(path: impl AsRef<Path>, key: &str) -> String {
    value_in(&read(path), key)
}

pub fn value_in(body: &str, key: &str) -> String {
    body.split('\n')
        .find_map(|l| l.strip_prefix(key)?.strip_prefix('='))
        .unwrap_or("")
        .to_string()
}

pub fn is_file(p: impl AsRef<Path>) -> bool {
    p.as_ref().is_file()
}

pub fn is_dir(p: impl AsRef<Path>) -> bool {
    p.as_ref().is_dir()
}

pub fn nonempty(p: impl AsRef<Path>) -> bool {
    fs::metadata(p).is_ok_and(|m| m.len() > 0)
}

pub fn mode(p: impl AsRef<Path>) -> Option<u32> {
    fs::symlink_metadata(p)
        .ok()
        .map(|m| m.permissions().mode() & 0o7777)
}

pub fn executable(p: impl AsRef<Path>) -> bool {
    fs::metadata(p).is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
}

pub fn have(cmd: &str) -> bool {
    let path = std::env::var_os("PATH").unwrap_or_default();
    std::env::split_paths(&path).any(|dir| executable(dir.join(cmd)))
}

fn command(cmd: &str, args: &[&str]) -> Command {
    let mut c = Command::new(cmd);
    c.args(args).stdin(Stdio::null()).stderr(Stdio::null());
    c
}

fn code(s: ExitStatus) -> i32 {
    s.code().unwrap_or_else(|| 128 + s.signal().unwrap_or(0))
}

fn spawn_err(e: &io::Error) -> i32 {
    if e.kind() == io::ErrorKind::NotFound {
        127
    } else {
        126
    }
}

/// Код возврата команды, как его видел бы shell.
pub fn rc(cmd: &str, args: &[&str]) -> i32 {
    command(cmd, args)
        .stdout(Stdio::null())
        .status()
        .map_or_else(|e| spawn_err(&e), code)
}

pub fn ok(cmd: &str, args: &[&str]) -> bool {
    rc(cmd, args) == 0
}

pub fn run_bytes(cmd: &str, args: &[&str]) -> (i32, Vec<u8>) {
    match command(cmd, args).output() {
        Ok(o) => (code(o.status), o.stdout),
        Err(e) => (spawn_err(&e), Vec::new()),
    }
}

pub fn run(cmd: &str, args: &[&str]) -> (i32, String) {
    let (c, b) = run_bytes(cmd, args);
    (c, chomp(text(&b)))
}

/// Как `run`, но `input` передаётся в stdin. Только для коротких данных,
/// которые помещаются в буфер канала.
pub fn run_stdin(cmd: &str, args: &[&str], input: &str) -> (i32, String) {
    let res = command(cmd, args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .and_then(|mut child| {
            if let Some(mut stdin) = child.stdin.take() {
                // Если команда завершилась, не читая, её код скажет об этом.
                let _ = stdin.write_all(input.as_bytes());
            }
            child.wait_with_output()
        });
    match res {
        Ok(o) => (code(o.status), chomp(text(&o.stdout))),
        Err(e) => (spawn_err(&e), String::new()),
    }
}

pub fn out(cmd: &str, args: &[&str]) -> String {
    run(cmd, args).1
}

/// stdout и stderr вместе, код возврата не важен.
pub fn out_merged(cmd: &str) -> String {
    command(cmd, &[])
        .stderr(Stdio::piped())
        .output()
        .map(|o| text(&o.stdout) + "\n" + &text(&o.stderr))
        .unwrap_or_default()
}

/// Обход дерева без перехода по ссылкам, как `find`.
/// `visit` получает путь и тип; true останавливает обход.
pub fn walk(dir: &Path, depth: usize, visit: &mut dyn FnMut(&Path, fs::FileType) -> bool) -> bool {
    if depth == 0 {
        return false;
    }
    let Ok(entries) = fs::read_dir(dir) else {
        return false;
    };
    let mut list: Vec<(PathBuf, fs::FileType)> = entries
        .flatten()
        .filter_map(|e| Some((e.path(), e.file_type().ok()?)))
        .collect();
    list.sort_by(|a, b| a.0.cmp(&b.0));
    list.iter()
        .any(|(p, t)| visit(p, *t) || (t.is_dir() && walk(p, depth - 1, visit)))
}

/// Есть ли в файле или дереве строка, подходящая под условие.
pub fn grep_tree(path: impl AsRef<Path>, pred: &dyn Fn(&str) -> bool) -> bool {
    let path = path.as_ref();
    let hit = |p: &Path| read(p).split('\n').any(pred);
    if path.is_dir() {
        walk(path, usize::MAX, &mut |p, t| t.is_file() && hit(p))
    } else {
        hit(path)
    }
}
