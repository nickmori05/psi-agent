use serde::Serialize;
use std::fs;
use std::path::{Path, PathBuf};

const MAX_ENTRIES: usize = 20_000;
const MAX_FILE_BYTES: u64 = 2 * 1024 * 1024;
const IGNORED_DIRS: &[&str] = &[
    ".git", "node_modules", "target", "dist", "build", ".next", ".turbo",
    ".venv", "venv", "__pycache__", "coverage", ".DS_Store",
];

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RepoFileEntry {
    pub name: String,
    pub path: String,
    pub kind: String,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RepoFilesResult {
    pub entries: Vec<RepoFileEntry>,
    pub truncated: bool,
}

fn sorted_children(dir: &Path) -> Vec<fs::DirEntry> {
    let mut children: Vec<fs::DirEntry> = match fs::read_dir(dir) {
        Ok(entries) => entries.filter_map(Result::ok).collect(),
        Err(_) => return Vec::new(),
    };
    children.sort_by(|left, right| {
        let left_dir = left.file_type().map(|kind| kind.is_dir()).unwrap_or(false);
        let right_dir = right.file_type().map(|kind| kind.is_dir()).unwrap_or(false);
        right_dir
            .cmp(&left_dir)
            .then_with(|| left.file_name().to_string_lossy().to_lowercase().cmp(&right.file_name().to_string_lossy().to_lowercase()))
    });
    children
}

fn walk(dir: &Path, relative: &str, entries: &mut Vec<RepoFileEntry>, truncated: &mut bool) {
    if *truncated {
        return;
    }
    for child in sorted_children(dir) {
        if entries.len() >= MAX_ENTRIES {
            *truncated = true;
            return;
        }
        let name = child.file_name().to_string_lossy().to_string();
        let kind = match child.file_type() {
            Ok(kind) => kind,
            Err(_) => continue,
        };
        if kind.is_symlink() {
            continue;
        }
        if kind.is_dir() && IGNORED_DIRS.contains(&name.as_str()) {
            continue;
        }
        let child_relative = if relative.is_empty() {
            name.clone()
        } else {
            format!("{relative}/{name}")
        };
        if kind.is_dir() {
            entries.push(RepoFileEntry {
                name,
                path: child_relative.clone(),
                kind: "folder".to_string(),
            });
            walk(&child.path(), &child_relative, entries, truncated);
        } else if kind.is_file() {
            entries.push(RepoFileEntry {
                name,
                path: child_relative,
                kind: "file".to_string(),
            });
        }
    }
}

fn list_repo_files_inner(root: &str) -> Result<RepoFilesResult, String> {
    if root.is_empty() {
        return Err("Repository path is not available".to_string());
    }
    let root = Path::new(root);
    if !root.is_dir() {
        return Err(format!("Repository folder not found: {}", root.display()));
    }
    let mut entries = Vec::new();
    let mut truncated = false;
    walk(root, "", &mut entries, &mut truncated);
    Ok(RepoFilesResult { entries, truncated })
}

fn read_repo_file_inner(root: &str, file: &str) -> Result<String, String> {
    if root.is_empty() {
        return Err("Repository path is not available".to_string());
    }
    let root_path = fs::canonicalize(root).map_err(|error| format!("Repository folder not found: {error}"))?;
    if !root_path.is_dir() {
        return Err(format!("Repository folder not found: {}", root_path.display()));
    }
    let requested = PathBuf::from(file);
    if requested.is_absolute() {
        return Err("File path must be relative to the repository".to_string());
    }
    let resolved = fs::canonicalize(root_path.join(requested)).map_err(|error| format!("File not found: {error}"))?;
    if !resolved.starts_with(&root_path) {
        return Err("File is outside the repository".to_string());
    }
    let metadata = fs::metadata(&resolved).map_err(|error| error.to_string())?;
    if !metadata.is_file() {
        return Err("Not a file".to_string());
    }
    if metadata.len() > MAX_FILE_BYTES {
        return Err("File is too large to preview (>2 MB)".to_string());
    }
    let bytes = fs::read(&resolved).map_err(|error| error.to_string())?;
    if bytes.contains(&0) {
        return Err("Binary files can’t be previewed".to_string());
    }
    String::from_utf8(bytes).map_err(|_| "File is not UTF-8 text".to_string())
}

#[tauri::command]
pub async fn list_repo_files(root: String) -> Result<RepoFilesResult, String> {
    tauri::async_runtime::spawn_blocking(move || list_repo_files_inner(&root))
        .await
        .map_err(|error| format!("File listing failed: {error}"))?
}

#[tauri::command]
pub async fn read_repo_file(root: String, path: String) -> Result<String, String> {
    tauri::async_runtime::spawn_blocking(move || read_repo_file_inner(&root, &path))
        .await
        .map_err(|error| format!("File read failed: {error}"))?
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lists_and_reads_repo_files_safely() {
        let root = std::env::temp_dir().join(format!("psi-files-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(root.join("src")).unwrap();
        fs::create_dir_all(root.join("node_modules")).unwrap();
        fs::write(root.join("src/main.rs"), "fn main() {}\n").unwrap();
        fs::write(root.join("README.md"), "hello\n").unwrap();
        fs::write(root.join("node_modules/ignored.js"), "ignored\n").unwrap();

        let result = list_repo_files_inner(root.to_str().unwrap()).unwrap();
        assert!(!result.truncated);
        let paths: Vec<&str> = result.entries.iter().map(|entry| entry.path.as_str()).collect();
        assert!(paths.contains(&"src"));
        assert!(paths.contains(&"src/main.rs"));
        assert!(paths.contains(&"README.md"));
        assert!(!paths.iter().any(|path| path.starts_with("node_modules")));
        assert_eq!(read_repo_file_inner(root.to_str().unwrap(), "src/main.rs").unwrap(), "fn main() {}\n");
        assert!(read_repo_file_inner(root.to_str().unwrap(), "../outside.txt").is_err());
        fs::remove_dir_all(&root).unwrap();
    }
}
