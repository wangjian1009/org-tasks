//! 不可变的远端快照与本地合并祖先；远端发布独立于工作文件事务。
use super::transaction::{self, Plan};
use crate::{CoreError, LocalFileVersion, RemoteFileVersion};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;
use tokio::fs;

const INDEX: &str = ".sync/remote_base/current.json";
const BACKUP: &str = ".sync/remote_base/current.backup.json";
const GENERATIONS: &str = ".sync/remote_base/generations";

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(crate) struct Entry {
    revision: String,
    pub version: RemoteFileVersion,
    hash: Option<String>,
    sync_id: String,
}

#[derive(Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
struct Index {
    #[serde(default)]
    repo_id: String,
    version: u32,
    origin: String,
    #[serde(default)]
    generation: Option<String>,
    #[serde(default)]
    local: Option<String>,
    entries: BTreeMap<String, Entry>,
}

#[derive(Serialize, Deserialize)]
struct Manifest {
    version: u32,
    origin: String,
    entries: BTreeMap<String, Entry>,
}

#[derive(Clone, Default)]
pub(crate) struct Snapshot {
    id: Option<String>,
    entries: BTreeMap<String, Entry>,
    contents: BTreeMap<String, Option<Vec<u8>>>,
    paths: BTreeMap<String, String>,
    controls: BTreeMap<String, Vec<u8>>,
}

pub(crate) struct Update {
    pub path: String,
    pub bytes: Option<Vec<u8>>,
    pub version: RemoteFileVersion,
    pub sync_id: String,
}

pub(crate) struct Store {
    index: Index,
    origin: String,
    original: Option<Vec<u8>>,
    remote: Snapshot,
    ancestor: Snapshot,
}

fn encode<T: Serialize>(value: &T) -> Result<Vec<u8>, CoreError> {
    serde_json::to_vec(value).map_err(|_| CoreError::InvalidState("无法编码远端基线"))
}
fn invalid(message: &str) -> CoreError {
    CoreError::Store(message.into())
}
fn io(error: std::io::Error) -> CoreError {
    invalid(&format!("无法保存远端基线: {error}"))
}
fn validate_revision(value: &str) -> Result<(), CoreError> {
    if value.is_empty() || !value.bytes().all(|b| b.is_ascii_hexdigit() || b == b'-') {
        return Err(invalid("远端基线版本号无效"));
    }
    Ok(())
}
fn generation_path(id: &str) -> Result<String, CoreError> {
    validate_revision(id)?;
    Ok(format!("{GENERATIONS}/{id}"))
}
fn file_path(id: &str, path: &str) -> Result<String, CoreError> {
    super::validate_path(path)?;
    Ok(format!("{}/files/{path}", generation_path(id)?))
}

#[derive(Serialize, Deserialize)]
struct ProtectedIndex { version: u32, payload: Index, checksum: String }
fn checksum(index: &Index) -> Result<String, CoreError> {
    let bytes = encode(index)?;
    Ok(ring::digest::digest(&ring::digest::SHA256, &bytes).as_ref().iter().map(|byte| format!("{byte:02x}")).collect())
}
fn encode_index(index: &Index) -> Result<Vec<u8>, CoreError> {
    encode(&ProtectedIndex { version: 3, payload: index.clone(), checksum: checksum(index)? })
}
fn decode_index(bytes: &[u8]) -> Result<Index, CoreError> {
    let value: serde_json::Value = serde_json::from_slice(bytes).map_err(|_| invalid("远端基线索引无效"))?;
    match value.get("version").and_then(|version| version.as_u64()) {
        Some(2) => serde_json::from_value(value).map_err(|_| invalid("远端基线索引无效")),
        Some(3) => {
            let envelope: ProtectedIndex = serde_json::from_value(value).map_err(|_| invalid("远端基线索引无效"))?;
            if checksum(&envelope.payload)? != envelope.checksum { return Err(invalid("远端基线索引 checksum 校验失败")); }
            Ok(envelope.payload)
        }
        _ => Err(invalid("远端基线格式版本无效")),
    }
}
async fn validate_index(root: &Path, index: &Index, repo_id: &str) -> Result<(), CoreError> {
    if index.version != 2 || (!index.repo_id.is_empty() && index.repo_id != repo_id) {
        return Err(invalid("远端基线索引身份或格式不一致"));
    }
    let id = index.generation.as_deref().ok_or_else(|| invalid("远端基线缺少当前目录"))?;
    let remote = manifest(root, id, &index.origin).await?;
    if remote.entries != index.entries { return Err(invalid("远端基线索引与清单不一致")); }
    let local = index.local.as_deref().ok_or_else(|| invalid("远端基线缺少本地合并祖先"))?;
    if local != id { manifest(root, local, &index.origin).await?; }
    Ok(())
}
async fn read_index(root: &Path) -> Result<(Option<Vec<u8>>, Index), CoreError> {
    read_index_with_repair(root, true).await
}

async fn read_index_with_repair(root: &Path, repair: bool) -> Result<(Option<Vec<u8>>, Index), CoreError> {
    let primary = transaction::read(root, INDEX).await?;
    let backup = transaction::read(root, BACKUP).await?;
    let repo_id = crate::model::service::read_repo_id(&root.join(".sync/id")).await
        .map_err(|_| invalid("无法读取基线仓库身份"))?;
    if primary.is_none() && backup.is_none() {
        match fs::read_dir(root.join(GENERATIONS)).await {
            Ok(mut entries) => {
                if entries.next_entry().await.map_err(io)?.is_some() { return Err(invalid("远端基线索引丢失，已保留基线目录")); }
            },
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {},
            Err(error) => return Err(io(error)),
        }
        return Ok((None, Index { version: 2, repo_id, ..Default::default() }));
    }
    let mut valid = Vec::new();
    let mut failure = None;
    for bytes in [&primary, &backup].into_iter().flatten() {
        match decode_index(bytes) {
            Ok(index) => match validate_index(root, &index, &repo_id).await {
                Ok(()) => valid.push(index),
                Err(error) => failure = Some(error),
            },
            Err(error) => failure = Some(error),
        }
    }
    let Some(mut index) = valid.first().cloned() else { return Err(failure.unwrap_or_else(|| invalid("远端基线索引无效"))); };
    if valid.iter().any(|other| other != &index) { return Err(invalid("远端基线主索引与副本不一致")); }
    index.repo_id = repo_id;
    let encoded = encode_index(&index)?;
    if repair && (primary.as_ref() != Some(&encoded) || backup.as_ref() != Some(&encoded)) {
        let mut plan = Plan::default();
        plan.set(root, INDEX.into(), Some(encoded.clone())).await?;
        plan.set(root, BACKUP.into(), Some(encoded.clone())).await?;
        plan.commit(root).await?;
    }
    Ok((Some(encoded), index))
}

/// 仅校验索引和清单，不修复副本、不加载正文，也不获取仓库锁。
pub(crate) async fn remote_versions(
    root: &Path,
    origin: &str,
) -> Result<Option<BTreeMap<String, RemoteFileVersion>>, CoreError> {
    let (original, index) = read_index_with_repair(root, false).await?;
    if original.is_none() || index.origin != origin {
        return Ok(None);
    }
    Ok(Some(index.entries.into_iter()
        .filter(|(_, entry)| entry.hash.is_some())
        .map(|(path, entry)| (path, entry.version))
        .collect()))
}

async fn manifest(root: &Path, id: &str, origin: &str) -> Result<Manifest, CoreError> {
    let bytes = transaction::read(root, &format!("{}/manifest.json", generation_path(id)?))
        .await?
        .ok_or_else(|| invalid("远端基线清单丢失"))?;
    let value: Manifest =
        serde_json::from_slice(&bytes).map_err(|_| invalid("远端基线清单无效"))?;
    if value.version != 1 || value.origin != origin {
        return Err(invalid("远端基线清单版本或来源不一致"));
    }
    for (path, entry) in &value.entries {
        super::validate_path(path)?;
        if entry.revision != id {
            return Err(invalid("远端基线清单引用了其他目录"));
        }
    }
    Ok(value)
}

async fn load_snapshot(
    root: &Path,
    id: Option<String>,
    entries: BTreeMap<String, Entry>,
) -> Result<Snapshot, CoreError> {
    let mut result = Snapshot {
        id,
        entries,
        ..Default::default()
    };
    for (path, entry) in &result.entries {
        super::validate_path(path)?;
        let source = file_path(
            result
                .id
                .as_deref()
                .ok_or_else(|| invalid("远端基线缺少目录"))?,
            path,
        )?;
        if result.id.is_some() {
            let metadata_path = format!("{source}.meta.json");
            let metadata = transaction::read(root, &metadata_path)
                .await?
                .ok_or_else(|| invalid("基线文件的同级版本元数据丢失"))?;
            let actual: Entry = serde_json::from_slice(&metadata)
                .map_err(|_| invalid("基线文件的同级版本元数据无效"))?;
            if actual != *entry {
                return Err(invalid("基线文件的 ETag 元数据与清单不一致"));
            }
            result.controls.insert(metadata_path, metadata);
        }
        let bytes = if entry.hash.is_some() || result.id.is_none() {
            transaction::read(root, &source)
                .await?
                .ok_or_else(|| invalid("远端基线正文或删除标记丢失"))?
        } else {
            Vec::new()
        };
        if let Some(hash) = &entry.hash {
            if *hash != LocalFileVersion::from_bytes(&bytes).content_hash {
                return Err(invalid("远端基线正文与版本不一致"));
            }
            if result.id.is_some() && entry.version.size.is_some_and(|v| v != bytes.len() as i64) {
                return Err(invalid("基线文件长度与版本元数据不一致"));
            }
            result.contents.insert(path.clone(), Some(bytes));
            result.paths.insert(path.clone(), source);
        } else {
            if !bytes.is_empty() {
                return Err(invalid("远端删除基线标记必须为空"));
            }
            result.contents.insert(path.clone(), None);
        }
    }
    if let Some(id) = &result.id {
        let path = format!("{}/manifest.json", generation_path(id)?);
        result.controls.insert(
            path.clone(),
            transaction::read(root, &path)
                .await?
                .ok_or_else(|| invalid("远端基线清单丢失"))?,
        );
    }
    Ok(result)
}

impl Store {
    pub async fn load(root: &Path, origin: &str) -> Result<Self, CoreError> {
        let (original, index) = read_index(root).await?;
        let (remote, ancestor) = if original.is_some() {
            // 远端版本只在原来源内有效。本地合并祖先仍用于计算本机差异。
            let remote = if index.origin == origin {
                load_snapshot(root, index.generation.clone(), index.entries.clone()).await?
            } else {
                Snapshot::default()
            };
            let local = index
                .local
                .as_ref()
                .ok_or_else(|| invalid("远端基线缺少本地合并祖先"))?;
            let ancestor = if Some(local) == remote.id.as_ref() {
                remote.clone()
            } else {
                let value = manifest(root, local, &index.origin).await?;
                load_snapshot(root, Some(local.clone()), value.entries).await?
            };
            (remote, ancestor)
        } else {
            (Snapshot::default(), Snapshot::default())
        };
        Ok(Self {
            index,
            origin: origin.into(),
            original,
            remote,
            ancestor,
        })
    }

    pub fn sources(&self) -> BTreeMap<String, Option<Vec<u8>>> {
        self.ancestor.contents.clone()
    }
    #[cfg(test)]
    pub fn state(&self, path: &str) -> Option<&Option<Vec<u8>>> {
        self.ancestor.contents.get(path)
    }
    pub fn remote_state(&self, path: &str) -> Option<&Option<Vec<u8>>> {
        self.remote.contents.get(path)
    }
    pub fn version(&self, path: &str) -> Option<&RemoteFileVersion> {
        self.remote.entries.get(path).map(|e| &e.version)
    }
    pub fn paths(&self) -> impl Iterator<Item = &String> {
        self.ancestor
            .contents
            .keys()
            .chain(self.remote.contents.keys())
    }
    pub fn guard(&self, plan: &mut Plan) {
        plan.guards.push((INDEX.into(), self.original.clone()));
        plan.guards.push((BACKUP.into(), self.original.clone()));
        for snapshot in [&self.ancestor, &self.remote] {
            plan.guards.extend(
                snapshot
                    .controls
                    .iter()
                    .map(|(p, b)| (p.clone(), Some(b.clone()))),
            );
            for (path, source) in &snapshot.paths {
                plan.guards
                    .push((source.clone(), snapshot.contents[path].clone()));
            }
        }
    }

    // 调用者持有同步锁；目录未发布前只有本轮能访问，正文只创建、不原地改写。
    async fn build(
        &self,
        root: &Path,
        source: &Snapshot,
        updates: Vec<Update>,
    ) -> Result<Snapshot, CoreError> {
        let mut next = source.clone();
        for update in updates {
            super::validate_path(&update.path)?;
            let hash = update
                .bytes
                .as_deref()
                .map(|v| LocalFileVersion::from_bytes(v).content_hash);
            if next
                .entries
                .get(&update.path)
                .is_some_and(|e| e.hash == hash && e.version == update.version)
            {
                continue;
            }
            next.entries.insert(
                update.path.clone(),
                Entry {
                    revision: String::new(),
                    version: update.version,
                    hash,
                    sync_id: update.sync_id,
                },
            );
            next.contents.insert(update.path, update.bytes);
        }
        // 远端切换时为本地祖先生成匹配新索引的清单，正文继续复用不可变的旧代。
        if next.entries == source.entries && source.id.is_some() && self.index.origin == self.origin {
            return Ok(source.clone());
        }
        if self.remote.id.is_some()
            && next.entries.len() == self.remote.entries.len()
            && next.entries.iter().all(|(p, e)| {
                self.remote
                    .entries
                    .get(p)
                    .is_some_and(|r| e.hash == r.hash && e.version == r.version)
            })
        {
            return Ok(self.remote.clone());
        }
        let id = crate::model::service::generate_repo_id()?;
        let directory = generation_path(&id)?;
        transaction::ensure_directory(root, GENERATIONS).await?;
        fs::create_dir(root.join(&directory)).await.map_err(io)?;
        let mut parents = BTreeSet::new();
        next.paths.clear();
        next.controls.clear();
        for (path, entry) in &mut next.entries {
            entry.revision = id.clone();
            let destination = file_path(&id, path)?;
            let parent = Path::new(&destination).parent().unwrap().to_str().unwrap();
            transaction::ensure_directory(root, parent).await?;
            let metadata = encode(entry)?;
            let metadata_path = format!("{destination}.meta.json");
            crate::model::write_intent::write_new(&root.join(&metadata_path), &metadata).await?;
            next.controls.insert(metadata_path, metadata);
            parents.insert(parent.to_owned());
            let Some(bytes) = &next.contents[path] else {
                continue;
            };
            let mut linked = false;
            for old in [source, &self.remote, &self.ancestor] {
                if old.contents.get(path).and_then(|v| v.as_deref()) != Some(bytes.as_slice()) {
                    continue;
                }
                if let Some(previous) = old.paths.get(path) {
                    let previous = transaction::target(root, previous).await?;
                    // 文件系统不支持硬链接时退回创建独立副本。
                    linked = fs::hard_link(previous, root.join(&destination))
                        .await
                        .is_ok();
                    if linked {
                        break;
                    }
                }
            }
            if !linked {
                crate::model::write_intent::write_new(&root.join(&destination), bytes).await?;
            }
            parents.insert(parent.to_owned());
            next.paths.insert(path.clone(), destination);
        }
        for parent in parents.iter().rev() {
            transaction::sync_dir(&root.join(parent)).await?;
        }
        let value = Manifest {
            version: 1,
            origin: self.origin.clone(),
            entries: next.entries.clone(),
        };
        let manifest_path = format!("{directory}/manifest.json");
        let manifest_bytes = encode(&value)?;
        crate::model::write_intent::write_new(&root.join(&manifest_path), &manifest_bytes).await?;
        next.controls.insert(manifest_path, manifest_bytes);
        transaction::sync_dir(&root.join(&directory)).await?;
        transaction::sync_dir(&root.join(GENERATIONS)).await?;
        next.id = Some(id);
        Ok(next)
    }

    pub async fn prepare_remote(
        &self,
        root: &Path,
        updates: Vec<Update>,
    ) -> Result<Snapshot, CoreError> {
        self.build(root, &self.remote, updates).await
    }

    // 发布远端事实不读取或写入工作文件；旧祖先与新远端在同一原子索引中发布。
    pub async fn publish(&mut self, root: &Path, remote: Snapshot) -> Result<(), CoreError> {
        if transaction::read(root, INDEX).await? != self.original || transaction::read(root, BACKUP).await? != self.original {
            return Err(CoreError::InvalidState("远端基线在发布期间改变"));
        }
        let ancestor = self.build(root, &self.ancestor, Vec::new()).await?;
        let index = Index {
            repo_id: self.index.repo_id.clone(),
            version: 2,
            origin: self.origin.clone(),
            generation: remote.id.clone(),
            local: ancestor.id.clone(),
            entries: remote.entries.clone(),
        };
        let bytes = encode_index(&index)?;
        if self.original.as_ref() != Some(&bytes) {
            let mut plan = Plan::default();
            plan.set(root, INDEX.into(), Some(bytes.clone())).await?;
            plan.set(root, BACKUP.into(), Some(bytes.clone())).await?;
            plan.commit(root).await?;
        }
        self.index = index;
        self.original = Some(bytes);
        self.remote = remote;
        self.ancestor = ancestor;
        Ok(())
    }

    // 本地事务只推进已处理路径的合并祖先；被过滤路径保留原祖先。
    pub async fn stage_applied(
        &self,
        root: &Path,
        paths: &[String],
        plan: &mut Plan,
    ) -> Result<(), CoreError> {
        let updates = paths
            .iter()
            .map(|path| Update {
                path: path.clone(),
                bytes: self.remote.contents[path].clone(),
                version: self.remote.entries[path].version.clone(),
                sync_id: self.remote.entries[path].sync_id.clone(),
            })
            .collect();
        let local = self.build(root, &self.ancestor, updates).await?;
        let mut index = self.index.clone();
        index.local = local.id;
        self.guard(plan);
        let bytes = encode_index(&index)?;
        plan.set(root, INDEX.into(), Some(bytes.clone())).await?;
        plan.set(root, BACKUP.into(), Some(bytes)).await
    }

    // 仅在取得同步锁后、构造新目录之前回收；当前远端和本地祖先始终保留。
    pub async fn cleanup(&self, root: &Path) -> Result<(), CoreError> {
        let directory = root.join(GENERATIONS);
        let mut entries = match fs::read_dir(&directory).await {
            Ok(entries) => entries,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(()),
            Err(e) => return Err(io(e)),
        };
        while let Some(entry) = entries.next_entry().await.map_err(io)? {
            let name = entry
                .file_name()
                .into_string()
                .map_err(|_| invalid("基线目录名编码无效"))?;
            validate_revision(&name)?;
            if !entry.file_type().await.map_err(io)?.is_dir() {
                return Err(invalid("基线目录类型无效"));
            }
            if self.index.generation.as_ref() != Some(&name) && self.index.local.as_ref() != Some(&name) {
                fs::remove_dir_all(entry.path()).await.map_err(io)?;
            }
        }
        transaction::sync_dir(&directory).await
    }
}

/// 通知基线只读取远端索引中的内容哈希，不扫描不可变正文。
pub(crate) async fn notification_baseline(
    root: &Path,
) -> Result<Option<BTreeMap<String, Option<String>>>, CoreError> {
    let (original, index) = read_index(root).await?;
    for path in index.entries.keys() { super::validate_path(path)?; }
    Ok(original.map(|_| index.entries.into_iter().map(|(path, entry)| (path, entry.hash)).collect()))
}

#[cfg(test)]
mod tests {
    use super::*;

    async fn repository() -> (crate::OrgRepo, std::path::PathBuf) {
        let root = std::env::temp_dir().join(format!(
            "org-snapshot-{}",
            crate::model::service::generate_repo_id().unwrap()
        ));
        fs::create_dir(&root).await.unwrap();
        let mut repo = crate::OrgRepo::new(root.to_string_lossy().into()).unwrap();
        repo.load::<crate::webdav::WebDavSyncPolicy>()
            .await
            .unwrap();
        (repo, root)
    }
    fn update(path: &str, text: Option<&str>) -> Update {
        Update {
            path: path.into(),
            bytes: text.map(|v| v.as_bytes().to_vec()),
            version: RemoteFileVersion {
                etag: text.map(|v| format!("\"{v}\"")),
                modified_at: None,
                size: text.map(|v| v.len() as i64),
            },
            sync_id: "fixture".into(),
        }
    }
    async fn apply(store: &Store, root: &Path, paths: &[&str]) {
        let mut plan = Plan::default();
        store
            .stage_applied(
                root,
                &paths.iter().map(|v| (*v).into()).collect::<Vec<_>>(),
                &mut plan,
            )
            .await
            .unwrap();
        plan.commit(root).await.unwrap();
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn unchanged_files_link_only_immutable_snapshots_and_preserve_the_old_ancestor() {
        use std::os::unix::fs::MetadataExt;
        let (_, root) = repository().await;
        let mut store = Store::load(&root, "origin").await.unwrap();
        let first = store
            .prepare_remote(
                &root,
                vec![
                    update("a.org", Some("A")),
                    update("nested/b.org", Some("B")),
                ],
            )
            .await
            .unwrap();
        store.publish(&root, first).await.unwrap();
        apply(&store, &root, &["a.org", "nested/b.org"]).await;
        let mut store = Store::load(&root, "origin").await.unwrap();
        let old_path = root.join(&store.remote.paths["a.org"]);
        fs::write(root.join("a.org"), b"A").await.unwrap();
        let next = store
            .prepare_remote(&root, vec![update("nested/b.org", Some("changed"))])
            .await
            .unwrap();
        assert_eq!(
            fs::metadata(&old_path).await.unwrap().ino(),
            fs::metadata(root.join(&next.paths["a.org"]))
                .await
                .unwrap()
                .ino()
        );
        assert_ne!(
            fs::metadata(root.join("a.org")).await.unwrap().ino(),
            fs::metadata(&old_path).await.unwrap().ino()
        );
        store.publish(&root, next).await.unwrap();
        fs::write(root.join("a.org"), b"edited").await.unwrap();
        let reopened = Store::load(&root, "origin").await.unwrap();
        assert_eq!(
            reopened.remote_state("a.org").unwrap().as_deref(),
            Some(b"A".as_slice())
        );
        assert_eq!(
            reopened.state("nested/b.org").unwrap().as_deref(),
            Some(b"B".as_slice())
        );
        assert_eq!(
            reopened.remote_state("nested/b.org").unwrap().as_deref(),
            Some(b"changed".as_slice())
        );
        fs::remove_dir_all(root).await.unwrap();
    }

    #[tokio::test]
    async fn unpublished_generations_are_ignored_and_cleanup_preserves_both_live_references() {
        let (_, root) = repository().await;
        let mut store = Store::load(&root, "origin").await.unwrap();
        let first = store
            .prepare_remote(&root, vec![update("a.org", Some("A"))])
            .await
            .unwrap();
        store.publish(&root, first).await.unwrap();
        let abandoned = store
            .prepare_remote(&root, vec![update("a.org", Some("unpublished"))])
            .await
            .unwrap();
        let id = abandoned.id.unwrap();
        let reopened = Store::load(&root, "origin").await.unwrap();
        assert_eq!(
            reopened.remote_state("a.org").unwrap().as_deref(),
            Some(b"A".as_slice())
        );
        reopened.cleanup(&root).await.unwrap();
        assert!(!root.join(generation_path(&id).unwrap()).exists());
        assert!(
            root.join(generation_path(reopened.remote.id.as_ref().unwrap()).unwrap())
                .exists()
        );
        assert!(
            root.join(generation_path(reopened.ancestor.id.as_ref().unwrap()).unwrap())
                .exists()
        );
        fs::remove_dir_all(root).await.unwrap();
    }

    #[tokio::test]
    async fn switching_origin_preserves_published_references_and_the_unapplied_ancestor() {
        let (_, root) = repository().await;
        let mut previous = Store::load(&root, "previous").await.unwrap();
        let first = previous
            .prepare_remote(&root, vec![update("a.org", Some("A"))])
            .await.unwrap();
        previous.publish(&root, first).await.unwrap();
        apply(&previous, &root, &["a.org"]).await;
        let mut previous = Store::load(&root, "previous").await.unwrap();
        let latest = previous
            .prepare_remote(&root, vec![update("a.org", Some("old remote edit"))])
            .await.unwrap();
        previous.publish(&root, latest).await.unwrap();

        let mut next = Store::load(&root, "next").await.unwrap();
        assert!(next.version("a.org").is_none());
        next.cleanup(&root).await.unwrap();
        // 下载中断时，磁盘索引所指向的两代仍可供原来源恢复。
        let reopened = Store::load(&root, "previous").await.unwrap();
        assert_eq!(reopened.remote.contents, previous.remote.contents);
        assert_eq!(reopened.ancestor.contents, previous.ancestor.contents);

        let latest = next
            .prepare_remote(&root, vec![update("a.org", Some("new remote edit"))])
            .await.unwrap();
        next.publish(&root, latest).await.unwrap();
        // 新远端已发布但本地还未提交，重启仍从原祖先计算本机差异。
        let reopened = Store::load(&root, "next").await.unwrap();
        assert_eq!(reopened.ancestor.contents, previous.ancestor.contents);
        assert_eq!(reopened.remote_state("a.org").unwrap().as_deref(), Some(b"new remote edit".as_slice()));
        assert!(remote_versions(&root, "previous").await.unwrap().is_none());
        fs::remove_dir_all(root).await.unwrap();
    }

    #[tokio::test]
    async fn filtered_paths_keep_their_own_merge_ancestor_and_deletions_differ_from_empty_files() {
        let (_, root) = repository().await;
        let mut store = Store::load(&root, "origin").await.unwrap();
        let first = store
            .prepare_remote(
                &root,
                vec![update("a.org", Some("A")), update("b.org", Some("B"))],
            )
            .await
            .unwrap();
        store.publish(&root, first).await.unwrap();
        apply(&store, &root, &["a.org", "b.org"]).await;
        let mut store = Store::load(&root, "origin").await.unwrap();
        let next = store
            .prepare_remote(
                &root,
                vec![update("a.org", Some("")), update("b.org", None)],
            )
            .await
            .unwrap();
        store.publish(&root, next).await.unwrap();
        apply(&store, &root, &["a.org"]).await;
        let reopened = Store::load(&root, "origin").await.unwrap();
        assert_eq!(
            reopened.state("a.org").unwrap().as_deref(),
            Some(b"".as_slice())
        );
        assert_eq!(
            reopened.state("b.org").unwrap().as_deref(),
            Some(b"B".as_slice())
        );
        assert_eq!(reopened.remote_state("b.org"), Some(&None));
        assert!(reopened.remote_state("unknown.org").is_none());
        fs::remove_dir_all(root).await.unwrap();
    }

    #[tokio::test]
    async fn etag_only_change_creates_paired_metadata_and_corrupted_sidecars_are_rejected() {
        let (_, root) = repository().await;
        let mut store = Store::load(&root, "origin").await.unwrap();
        let first = store
            .prepare_remote(&root, vec![update("a.org", Some("same"))])
            .await
            .unwrap();
        store.publish(&root, first).await.unwrap();
        let mut changed = update("a.org", Some("same"));
        changed.version.etag = Some("\"new-etag\"".into());
        let next = store.prepare_remote(&root, vec![changed]).await.unwrap();
        store.publish(&root, next).await.unwrap();
        let reopened = Store::load(&root, "origin").await.unwrap();
        assert_eq!(
            reopened.version("a.org").unwrap().etag.as_deref(),
            Some("\"new-etag\"")
        );
        let metadata = root.join(format!("{}.meta.json", reopened.remote.paths["a.org"]));
        let mut entry: Entry = serde_json::from_slice(&fs::read(&metadata).await.unwrap()).unwrap();
        entry.version.etag = Some("\"wrong\"".into());
        fs::write(&metadata, encode(&entry).unwrap()).await.unwrap();
        assert!(Store::load(&root, "origin").await.is_err());
        fs::remove_dir_all(root).await.unwrap();
    }

    #[tokio::test]
    async fn obsolete_index_requires_reset_instead_of_implicit_migration() {
        let (mut repo, root) = repository().await;
        transaction::ensure_directory(&root, ".sync/remote_base")
            .await
            .unwrap();
        fs::write(
            root.join(INDEX),
            br#"{"version":1,"origin":"origin","entries":{}}"#,
        )
        .await
        .unwrap();
        assert!(Store::load(&root, "origin").await.is_err());
        repo.reset(None).await.unwrap();
        assert!(
            Store::load(&root, "origin")
                .await
                .unwrap()
                .remote
                .contents
                .is_empty()
        );
        fs::remove_dir_all(root).await.unwrap();
    }
    #[tokio::test]
    async fn protected_index_repairs_corruption_and_deletion_and_rejects_total_loss() {
        let (_, root) = repository().await;
        let mut store = Store::load(&root, "origin").await.unwrap();
        let remote = store.prepare_remote(&root, vec![update("a.org", Some("A"))]).await.unwrap();
        store.publish(&root, remote).await.unwrap();
        let expected = fs::read(root.join(INDEX)).await.unwrap();
        fs::write(root.join(INDEX), b"{broken").await.unwrap();
        Store::load(&root, "origin").await.unwrap();
        assert_eq!(fs::read(root.join(INDEX)).await.unwrap(), expected);
        fs::remove_file(root.join(INDEX)).await.unwrap();
        notification_baseline(&root).await.unwrap();
        assert_eq!(fs::read(root.join(INDEX)).await.unwrap(), expected);
        fs::remove_file(root.join(INDEX)).await.unwrap();
        fs::remove_file(root.join(BACKUP)).await.unwrap();
        assert!(notification_baseline(&root).await.unwrap_err().to_string().contains("丢失"));
        assert!(Store::load(&root, "origin").await.is_err());
        fs::remove_dir_all(root).await.unwrap();
    }
    #[tokio::test]
    async fn protected_index_rejects_checksum_damage_and_two_valid_disagreeing_copies() {
        let (_, root) = repository().await;
        let mut store = Store::load(&root, "origin").await.unwrap();
        let remote = store.prepare_remote(&root, vec![update("a.org", Some("A"))]).await.unwrap();
        store.publish(&root, remote).await.unwrap();
        let first = fs::read(root.join(INDEX)).await.unwrap();
        let remote = store.prepare_remote(&root, vec![update("a.org", Some("B"))]).await.unwrap();
        store.publish(&root, remote).await.unwrap();
        let second = fs::read(root.join(INDEX)).await.unwrap();
        fs::write(root.join(BACKUP), &first).await.unwrap();
        assert!(notification_baseline(&root).await.unwrap_err().to_string().contains("不一致"));
        let mut damaged: serde_json::Value = serde_json::from_slice(&second).unwrap();
        damaged["payload"]["entries"]["a.org"]["hash"]="changed".into();
        let damaged=serde_json::to_vec(&damaged).unwrap();
        for path in [INDEX,BACKUP] { fs::write(root.join(path),&damaged).await.unwrap(); }
        assert!(notification_baseline(&root).await.unwrap_err().to_string().contains("checksum"));
        fs::remove_dir_all(root).await.unwrap();
    }
    #[tokio::test]
    async fn legacy_index_migrates_only_after_manifest_validation() {
        let (_, root) = repository().await;
        let mut store = Store::load(&root, "origin").await.unwrap();
        let remote = store.prepare_remote(&root, vec![update("a.org", Some("A"))]).await.unwrap();
        store.publish(&root, remote).await.unwrap();
        fs::write(root.join(INDEX), encode(&store.index).unwrap()).await.unwrap();
        fs::remove_file(root.join(BACKUP)).await.unwrap();
        notification_baseline(&root).await.unwrap();
        let bytes=fs::read(root.join(INDEX)).await.unwrap();
        assert_eq!(bytes,fs::read(root.join(BACKUP)).await.unwrap());
        assert_eq!(serde_json::from_slice::<serde_json::Value>(&bytes).unwrap()["version"],3);
        fs::remove_dir_all(root).await.unwrap();
    }

}
