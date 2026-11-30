//! 备份包的打包与恢复。
//!
//! 备份是一个 zip 文件，包内保存应用配置 YAML 原文、仓库目录清单和全部仓库的 Org 文件原文。
//! 恢复时按清单把 Org 文件写回原仓库目录，配置 YAML 交回宿主写入应用设置。

use crate::CoreError;
use std::collections::BTreeMap;
use std::io::{Read, Write};
use std::path::Path;

/// 打包结果，供宿主展示备份规模。
#[derive(Clone, Debug, Default, PartialEq, Eq, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub struct BackupPackResult {
    /// 写入备份包的 Org 文件数量。
    pub file_count: usize,
    /// Org 文件原文总字节数。
    pub total_bytes: u64,
}

/// 单个仓库的备份来源：稳定身份、根目录与仓库内 Org 文件原文。
pub(crate) struct BackupRepository {
    pub(crate) id: String,
    pub(crate) root_directory: String,
    pub(crate) files: Vec<BackupFile>,
}

/// 仓库内一个 Org 文件的相对路径与原文字节。
pub(crate) struct BackupFile {
    pub(crate) path: String,
    pub(crate) content: Vec<u8>,
}

const CONFIG_ENTRY: &str = "config.orgtasks";
const REPOSITORIES_ENTRY: &str = "repositories.txt";
const FILES_PREFIX: &str = "files/";

/// 把配置 YAML 与仓库文件写入 output_path 指定的 zip。
pub(crate) fn pack(
    config_yaml: &str,
    repositories: &[BackupRepository],
    output_path: &Path,
) -> Result<BackupPackResult, CoreError> {
    if config_yaml.trim().is_empty() {
        return Err(CoreError::InvalidInput("备份配置不能为空"));
    }
    for repository in repositories {
        validate_repository(repository)?;
    }
    let mut result = BackupPackResult::default();
    let mut output =
        std::fs::File::create(output_path).map_err(|error| store("无法创建备份文件", error))?;
    {
        let options = zip::write::SimpleFileOptions::default()
            .compression_method(zip::CompressionMethod::Deflated);
        let mut writer = zip::ZipWriter::new(&mut output);
        write_entry(&mut writer, CONFIG_ENTRY, options, config_yaml.as_bytes())?;
        write_entry(
            &mut writer,
            REPOSITORIES_ENTRY,
            options,
            manifest(repositories).as_bytes(),
        )?;
        for repository in repositories {
            for file in &repository.files {
                let name = format!("{FILES_PREFIX}{}/{}", repository.id, file.path);
                write_entry(&mut writer, &name, options, &file.content)?;
                result.file_count += 1;
                result.total_bytes += file.content.len() as u64;
            }
        }
        writer.finish().map_err(zip_error)?;
    }
    output
        .flush()
        .map_err(|error| store("无法写入备份文件", error))?;
    Ok(result)
}

/// 解包备份 zip：Org 文件写回清单记录的仓库目录，返回包内配置 YAML 原文。
pub fn backup_unpack(zip_path: &Path) -> Result<String, CoreError> {
    let file = std::fs::File::open(zip_path).map_err(|error| store("无法读取备份文件", error))?;
    let mut archive = zip::ZipArchive::new(file).map_err(zip_error)?;
    let mut config_yaml: Option<String> = None;
    let mut roots: BTreeMap<String, String> = BTreeMap::new();
    for index in 0..archive.len() {
        let mut entry = archive.by_index(index).map_err(zip_error)?;
        if entry.is_dir() {
            continue;
        }
        let name = entry.name().to_owned();
        let mut content = Vec::new();
        entry.read_to_end(&mut content).map_err(zip_error)?;
        if name == CONFIG_ENTRY {
            config_yaml = Some(utf8(content, "备份包中的配置不是 UTF-8")?);
        } else if name == REPOSITORIES_ENTRY {
            roots = parse_manifest(&utf8(content, "备份包中的仓库清单不是 UTF-8")?)?;
        }
    }
    let config_yaml =
        config_yaml.ok_or(CoreError::InvalidInput("备份包中缺少 config.orgtasks"))?;
    for index in 0..archive.len() {
        let mut entry = archive.by_index(index).map_err(zip_error)?;
        if entry.is_dir() {
            continue;
        }
        let name = entry.name().to_owned();
        let Some(relative) = name.strip_prefix(FILES_PREFIX) else {
            continue;
        };
        let (repo_id, path) = relative
            .split_once('/')
            .ok_or(CoreError::InvalidInput("备份包中文件路径格式无效"))?;
        crate::model::validate_relative_path(path)?;
        let root = roots
            .get(repo_id)
            .ok_or(CoreError::InvalidInput("备份包缺少仓库目录记录"))?;
        let mut content = Vec::new();
        entry.read_to_end(&mut content).map_err(zip_error)?;
        restore(root, path, &content)?;
    }
    Ok(config_yaml)
}

fn write_entry(
    writer: &mut zip::ZipWriter<&mut std::fs::File>,
    name: &str,
    options: zip::write::SimpleFileOptions,
    content: &[u8],
) -> Result<(), CoreError> {
    writer
        .start_file(name, options)
        .map_err(zip_error)?;
    writer
        .write_all(content)
        .map_err(|error| store("无法写入备份条目", error))
}

/// 仓库清单每行记录 `<repo-id>\t<root-directory>`，恢复时据此定位写回目录。
fn manifest(repositories: &[BackupRepository]) -> String {
    repositories
        .iter()
        .map(|repository| format!("{}\t{}\n", repository.id, repository.root_directory))
        .collect()
}

fn parse_manifest(text: &str) -> Result<BTreeMap<String, String>, CoreError> {
    let mut roots = BTreeMap::new();
    for line in text.lines() {
        if line.trim().is_empty() {
            continue;
        }
        let (id, root) = line
            .split_once('\t')
            .ok_or(CoreError::InvalidInput("备份包仓库清单格式无效"))?;
        if !Path::new(root).is_absolute() {
            return Err(CoreError::InvalidInput(
                "备份包中的仓库目录必须是绝对路径",
            ));
        }
        if roots.insert(id.to_owned(), root.to_owned()).is_some() {
            return Err(CoreError::InvalidInput("备份包仓库清单存在重复仓库"));
        }
    }
    Ok(roots)
}

fn validate_repository(repository: &BackupRepository) -> Result<(), CoreError> {
    if repository.id.trim().is_empty() {
        return Err(CoreError::InvalidState("仓库身份缺失，无法备份"));
    }
    if repository.id.contains(['/', '\\', '\t', '\r', '\n'])
        || repository.id.split('/').any(|part| part == "." || part == "..")
    {
        return Err(CoreError::InvalidState("仓库身份不能用于备份包路径"));
    }
    if !Path::new(&repository.root_directory).is_absolute() {
        return Err(CoreError::InvalidState("仓库目录必须是绝对路径"));
    }
    if repository.root_directory.contains(['\\', '\t', '\r', '\n']) {
        return Err(CoreError::InvalidState("仓库目录不能写入备份清单"));
    }
    for file in &repository.files {
        crate::model::validate_relative_path(&file.path)?;
    }
    Ok(())
}

fn restore(root: &str, path: &str, content: &[u8]) -> Result<(), CoreError> {
    let root = Path::new(root);
    let target = root.join(path);
    if !target.starts_with(root) {
        return Err(CoreError::InvalidInput("备份包中文件路径格式无效"));
    }
    if let Some(parent) = target.parent() {
        std::fs::create_dir_all(parent).map_err(|error| store("无法创建仓库目录", error))?;
    }
    std::fs::write(&target, content).map_err(|error| store("无法写入 Org 文件", error))
}

fn utf8(content: Vec<u8>, message: &'static str) -> Result<String, CoreError> {
    String::from_utf8(content).map_err(|_| CoreError::InvalidInput(message))
}

fn store(action: &str, error: std::io::Error) -> CoreError {
    CoreError::Store(format!("{action}: {error}"))
}

fn zip_error(error: impl std::fmt::Display) -> CoreError {
    CoreError::Store(format!("备份包操作失败: {error}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    static SCRATCH_SEQUENCE: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

    fn scratch(name: &str) -> std::path::PathBuf {
        let sequence = SCRATCH_SEQUENCE.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let directory = std::env::temp_dir().join(format!(
            "org-tasks-backup-{name}-{}-{sequence}",
            std::process::id()
        ));
        std::fs::create_dir_all(&directory).unwrap();
        directory
    }

    fn repository(id: &str, root: &Path, files: &[(&str, &[u8])]) -> BackupRepository {
        BackupRepository {
            id: id.to_owned(),
            root_directory: root.to_str().unwrap().to_owned(),
            files: files
                .iter()
                .map(|(path, content)| BackupFile {
                    path: (*path).to_owned(),
                    content: content.to_vec(),
                })
                .collect(),
        }
    }

    fn crafted(name: &str, entries: &[(&str, &[u8])]) -> std::path::PathBuf {
        let zip = scratch(name).join("backup.zip");
        let options = zip::write::SimpleFileOptions::default();
        let mut writer = zip::ZipWriter::new(std::fs::File::create(&zip).unwrap());
        for (name, content) in entries {
            writer.start_file(*name, options).unwrap();
            writer.write_all(content).unwrap();
        }
        writer.finish().unwrap();
        zip
    }

    #[test]
    fn pack_then_unpack_restores_files_and_returns_configuration() {
        let directory = scratch("round-trip");
        let first = directory.join("first");
        let second = directory.join("second");
        std::fs::create_dir_all(first.join("projects")).unwrap();
        std::fs::create_dir_all(&second).unwrap();
        let zip = directory.join("backup.zip");
        let yaml = "format: org-tasks-config\nversion: 1\n";
        let result = pack(
            yaml,
            &[
                repository(
                    "repo-1",
                    &first,
                    &[
                        ("inbox.org", &b"* TODO Inbox\n"[..]),
                        ("projects/work.org", &b"* DONE Work\n"[..]),
                    ],
                ),
                repository("repo-2", &second, &[("notes.org", &b"* Note\n"[..])]),
            ],
            &zip,
        )
        .unwrap();
        assert_eq!(result, BackupPackResult { file_count: 3, total_bytes: 32 });
        std::fs::remove_dir_all(&first).unwrap();
        std::fs::remove_dir_all(&second).unwrap();

        assert_eq!(backup_unpack(&zip).unwrap(), yaml);
        assert_eq!(std::fs::read(first.join("inbox.org")).unwrap(), b"* TODO Inbox\n");
        assert_eq!(
            std::fs::read(first.join("projects/work.org")).unwrap(),
            b"* DONE Work\n"
        );
        assert_eq!(std::fs::read(second.join("notes.org")).unwrap(), b"* Note\n");
    }

    #[test]
    fn pack_without_files_keeps_configuration() {
        let directory = scratch("empty");
        let zip = directory.join("backup.zip");
        let yaml = "format: org-tasks-config\nversion: 1\nsettings:\n  repos: []\n";
        let result = pack(yaml, &[], &zip).unwrap();
        assert_eq!(result, BackupPackResult::default());
        assert_eq!(backup_unpack(&zip).unwrap(), yaml);
    }

    #[test]
    fn pack_rejects_empty_configuration() {
        let zip = scratch("empty-config").join("backup.zip");
        assert!(matches!(
            pack("  \n", &[], &zip),
            Err(CoreError::InvalidInput(_))
        ));
    }

    #[test]
    fn pack_rejects_relative_repository_root() {
        let directory = scratch("relative-root");
        let zip = directory.join("backup.zip");
        let repository = BackupRepository {
            id: "repo-1".into(),
            root_directory: "repositories/repo-1".into(),
            files: Vec::new(),
        };
        assert!(matches!(
            pack("format: org-tasks-config\n", &[repository], &zip),
            Err(CoreError::InvalidState(_))
        ));
    }

    #[test]
    fn unpack_rejects_missing_configuration() {
        let zip = crafted("missing-config", &[
            ("repositories.txt", &b"repo-1\t/backup/repo-1\n"[..]),
            ("files/repo-1/inbox.org", &b"* TODO Inbox\n"[..]),
        ]);
        assert!(matches!(
            backup_unpack(&zip),
            Err(CoreError::InvalidInput(_))
        ));
    }

    #[test]
    fn unpack_rejects_unknown_repository() {
        let zip = crafted("unknown-repository", &[
            ("config.orgtasks", &b"format: org-tasks-config\n"[..]),
            ("repositories.txt", &b"repo-1\t/backup/repo-1\n"[..]),
            ("files/repo-9/inbox.org", &b"* TODO Inbox\n"[..]),
        ]);
        assert!(matches!(
            backup_unpack(&zip),
            Err(CoreError::InvalidInput(_))
        ));
    }

    #[test]
    fn unpack_rejects_path_escape() {
        let zip = crafted("path-escape", &[
            ("config.orgtasks", &b"format: org-tasks-config\n"[..]),
            ("repositories.txt", &b"repo-1\t/backup/repo-1\n"[..]),
            ("files/repo-1/../escape.org", &b"* Escape\n"[..]),
        ]);
        assert!(matches!(
            backup_unpack(&zip),
            Err(CoreError::InvalidInput(_))
        ));
    }

    #[test]
    fn unpack_rejects_relative_manifest_root() {
        let zip = crafted("relative-manifest-root", &[
            ("config.orgtasks", &b"format: org-tasks-config\n"[..]),
            ("repositories.txt", &b"repo-1\tbackup/repo-1\n"[..]),
        ]);
        assert!(matches!(
            backup_unpack(&zip),
            Err(CoreError::InvalidInput(_))
        ));
    }
}
