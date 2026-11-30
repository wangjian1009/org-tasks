//! 备份打包：扫描 workspace 上全部已配置仓库，连同宿主配置写入一个 zip。
use super::{OrgWorkspace, process::Access};
use crate::backup::{BackupFile, BackupRepository};
use crate::model::service::scan_org_files;
use crate::shared_file_manager::SharedFileManager;
use crate::{BackupPackResult, CoreError, OrgRepo, OrgRepoId};
use std::path::Path;

impl OrgWorkspace {
    /// 把已配置仓库（含系统仓库）的 Org 文件与宿主配置打包为一个 zip。
    ///
    /// 启用同步的仓库由宿主通过 ~excluded_repository_ids~ 排除：其 Org 文件以远端为准，不进入备份包。
    /// 打包进入命令屏障，与文件修改互斥；配置 YAML 由宿主生成，core 只负责写入包内。
    pub async fn backup_pack(
        &self,
        config_yaml: &str,
        output_path: &Path,
        excluded_repository_ids: &[OrgRepoId],
    ) -> Result<BackupPackResult, CoreError> {
        let config_yaml = config_yaml.to_owned();
        let output_path = output_path.to_path_buf();
        let excluded = excluded_repository_ids.to_vec();
        self.request(Access::Exclusive, move |state| {
            Box::pin(async move {
                let repositories = collect(&state.repos, &excluded).await?;
                tokio::task::spawn_blocking(move || {
                    crate::backup::pack(&config_yaml, &repositories, &output_path)
                })
                .await
                .map_err(|_| CoreError::InvalidState("备份打包任务未能完成"))?
            })
        })
        .await
    }
}

/// 逐仓库取锁后扫描 Org 文件原文；备份保留仓库全部内容，不受任务扫描忽略规则影响。
async fn collect(repos: &[OrgRepo], excluded: &[OrgRepoId]) -> Result<Vec<BackupRepository>, CoreError> {
    let mut repositories = Vec::with_capacity(repos.len());
    for repo in repos {
        if excluded.contains(&repo.id) { continue }
        let root = Path::new(&repo.root_directory);
        let _guard = crate::model::access::enter(root, &repo.id).await?;
        let reads = SharedFileManager::new();
        let files = scan_org_files(root, &[], None, &reads).await?;
        reads.finish().await?;
        repositories.push(BackupRepository {
            id: repo.id.clone(),
            root_directory: repo.root_directory.clone(),
            files: files
                .into_iter()
                .map(|file| BackupFile {
                    path: file.path,
                    content: file.source_bytes,
                })
                .collect(),
        });
    }
    Ok(repositories)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn scratch(name: &str) -> std::path::PathBuf {
        let directory = std::env::temp_dir().join(format!(
            "org-tasks-workspace-backup-{name}-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&directory).unwrap();
        directory
    }

    fn zip_entry_names(path: &std::path::Path) -> Vec<String> {
        let file = std::fs::File::open(path).unwrap();
        let mut archive = zip::ZipArchive::new(file).unwrap();
        (0..archive.len())
            .map(|index| archive.by_index(index).unwrap().name().to_owned())
            .collect()
    }

    #[tokio::test]
    async fn backup_pack_covers_every_configured_repository_without_sync_metadata() {
        let directory = scratch("pack");
        let first = directory.join("first");
        let second = directory.join("second");
        std::fs::create_dir_all(first.join("archive")).unwrap();
        std::fs::create_dir_all(&second).unwrap();
        std::fs::write(first.join("inbox.org"), b"* TODO Inbox\n").unwrap();
        std::fs::write(first.join("archive/old.org"), b"* DONE Old\n").unwrap();
        std::fs::write(first.join("notes.txt"), b"not an org file\n").unwrap();
        std::fs::write(second.join("notes.org"), b"* Note\n").unwrap();
        let roots = vec![
            first.to_str().unwrap().to_owned(),
            second.to_str().unwrap().to_owned(),
        ];
        let workspace = OrgWorkspace::start(Vec::new()).await.unwrap();
        let statuses = workspace.configure_repository_roots(roots).await.unwrap();
        assert!(statuses.iter().all(|status| status.repo_id.is_some()));
        std::fs::write(first.join(".sync/history.org"), b"sync metadata\n").unwrap();

        let yaml = "format: org-tasks-config\nversion: 1\n";
        let zip = directory.join("backup.zip");
        let result = workspace.backup_pack(yaml, &zip, &[]).await.unwrap();
        assert_eq!(result, BackupPackResult { file_count: 3, total_bytes: 31 });

        std::fs::remove_dir_all(&first).unwrap();
        std::fs::remove_dir_all(&second).unwrap();
        assert_eq!(crate::backup_unpack(&zip).unwrap(), yaml);
        assert_eq!(std::fs::read(first.join("inbox.org")).unwrap(), b"* TODO Inbox\n");
        assert_eq!(std::fs::read(first.join("archive/old.org")).unwrap(), b"* DONE Old\n");
        assert_eq!(std::fs::read(second.join("notes.org")).unwrap(), b"* Note\n");
        assert!(!first.join("notes.txt").exists());
        assert!(!first.join(".sync/history.org").exists());
    }

    #[tokio::test]
    async fn backup_pack_skips_excluded_repositories() {
        let directory = scratch("pack-excluded");
        let local = directory.join("local");
        let synced = directory.join("synced");
        std::fs::create_dir_all(&local).unwrap();
        std::fs::create_dir_all(&synced).unwrap();
        std::fs::write(local.join("inbox.org"), b"* TODO Inbox\n").unwrap();
        std::fs::write(synced.join("tasks.org"), b"* TODO Remote\n").unwrap();
        let workspace = OrgWorkspace::start(Vec::new()).await.unwrap();
        let statuses = workspace
            .configure_repository_roots(vec![local.to_str().unwrap().to_owned(), synced.to_str().unwrap().to_owned()])
            .await
            .unwrap();
        let synced_id = statuses
            .iter()
            .find(|status| status.root_directory == synced.to_str().unwrap())
            .and_then(|status| status.repo_id.clone())
            .unwrap();

        let yaml = "format: org-tasks-config\nversion: 1\n";
        let zip = directory.join("backup.zip");
        let result = workspace.backup_pack(yaml, &zip, &[synced_id]).await.unwrap();
        assert_eq!(result, BackupPackResult { file_count: 1, total_bytes: 13 });

        let entries = zip_entry_names(&zip);
        assert!(entries.contains(&"repositories.txt".to_owned()));
        assert!(entries.iter().all(|entry| !entry.contains("tasks.org")));
    }
}
