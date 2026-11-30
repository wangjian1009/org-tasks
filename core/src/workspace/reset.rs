//! 工作区重置：恢复初始目录结构并清空仓库注册，配置文件由宿主理解与重建。
use super::{OrgWorkspace, process::Access};
use crate::CoreError;

impl OrgWorkspace {
    /// 删除指定仓库根目录并注销全部仓库与同步绑定，使工作区回到启动前的空状态。
    ///
    /// 只处理目录与注册信息，不读取、不解析、不写入任何配置文件；清空配置、重新登记
    /// 仓库并触发同步由宿主负责。目录缺失视为已清理。
    pub async fn reset_workspace(&self, root_directories: &[String]) -> Result<(), CoreError> {
        let roots = root_directories.to_vec();
        self.request(Access::Exclusive, move |state| {
            Box::pin(async move {
                for root in roots.iter().filter(|root| !root.is_empty()) {
                    match tokio::fs::remove_dir_all(root).await {
                        Ok(()) => Ok(()),
                        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
                        Err(error) => {
                            Err(CoreError::Store(format!("删除仓库目录 {root} 失败: {error}")))
                        }
                    }?;
                }
                state.sync_policies.clear();
                state.repos.clear();
                state.preview.invalidate();
                Ok(())
            })
        })
        .await
    }
}

#[cfg(test)]
mod tests {
    use crate::OrgWorkspace;

    #[tokio::test]
    async fn reset_workspace_removes_directories_and_clears_registrations() {
        let root = std::env::temp_dir().join(format!(
            "org-workspace-reset-{}",
            crate::model::service::generate_repo_id().unwrap()
        ));
        let first = root.join("first");
        let second = root.join("second");
        tokio::fs::create_dir_all(&first).await.unwrap();
        tokio::fs::create_dir_all(&second).await.unwrap();
        tokio::fs::write(first.join("inbox.org"), b"* TODO Inbox\n").await.unwrap();
        let roots = vec![
            first.to_string_lossy().into_owned(),
            second.to_string_lossy().into_owned(),
        ];
        let workspace = OrgWorkspace::start(Vec::new()).await.unwrap();
        let statuses = workspace.configure_repository_roots(roots.clone()).await.unwrap();
        assert_eq!(statuses.len(), 2);
        assert!(statuses.iter().all(|status| status.repo_id.is_some()));

        workspace.reset_workspace(&roots).await.unwrap();
        assert!(workspace.repos().is_empty());
        assert!(!first.exists());
        assert!(!second.exists());

        // 缺失目录可重复重置。
        workspace.reset_workspace(&roots).await.unwrap();
        tokio::fs::remove_dir_all(&root).await.ok();
    }
}
