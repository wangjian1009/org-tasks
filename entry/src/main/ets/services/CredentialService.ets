import { localizedText } from '../ui/LocalizedText'
// WebDAV 密码只保存在系统密码箱（Asset Store），键为服务器地址与账号；配置、备份包和本地文件都不写入密码。

import { util } from '@kit.ArkTS'
import { asset } from '@kit.AssetStoreKit'
import { cryptoFramework } from '@kit.CryptoArchitectureKit'

const ASSET_NOT_FOUND = 24000002

interface AssetError {
  code?: number
}

export class CredentialService {
  // 读取服务器与账号对应的密码；给出旧仓库编号时顺带把按编号保存的旧记录迁移到新键。
  static async passwordFor(url: string, username: string, legacyRepoId: string = ''): Promise<string> {
    const key = await credentialKey(url, username)
    if (!key) return ''
    const password = await readSecret(accountAlias(key))
    if (password) return password
    const legacy = await takeLegacySecret(legacyRepoId)
    if (legacy) await writeSecret(accountAlias(key), legacy)
    return legacy
  }

  // 保存服务器与账号对应的密码，空密码表示删除；旧仓库编号的记录同时清理。
  static async setWebDavPassword(url: string, username: string, password: string, legacyRepoId: string = ''): Promise<void> {
    const key = await credentialKey(url, username)
    if (key) {
      if (password) await writeSecret(accountAlias(key), password)
      else await removeSecret(accountAlias(key))
    }
    await takeLegacySecret(legacyRepoId)
  }

  static async clearWebDavPassword(url: string, username: string, legacyRepoId: string = ''): Promise<void> {
    await CredentialService.setWebDavPassword(url, username, '', legacyRepoId)
  }
}

async function readSecret(query: asset.AssetMap): Promise<string> {
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
  query.set(asset.Tag.RETURN_LIMIT, 1)
  let records: asset.AssetMap[]
  try {
    records = await asset.query(query)
  } catch (error) {
    if (errorCode(error) === ASSET_NOT_FOUND) {
      return ''
    }
    throw assetFailure(localizedText($r('app.string.text_failed_to_read_webdav_password')), error)
  }
  if (records.length === 0) {
    return ''
  }
  const secret = records[0].get(asset.Tag.SECRET)
  if (!(secret instanceof Uint8Array)) {
    throw new Error(localizedText($r('app.string.text_invalid_webdav_password_format_in_secure_storage')))
  }
  return util.TextDecoder.create('utf-8').decodeToString(secret)
}

async function writeSecret(attributes: asset.AssetMap, password: string): Promise<void> {
  attributes.set(asset.Tag.SECRET, toBytes(password))
  attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED)
  attributes.set(asset.Tag.IS_PERSISTENT, true)
  attributes.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE)
  try {
    await asset.add(attributes)
  } catch (error) {
    throw assetFailure(localizedText($r('app.string.text_failed_to_save_webdav_password')), error)
  }
}

async function removeSecret(alias: asset.AssetMap): Promise<void> {
  try {
    await asset.remove(alias)
  } catch (error) {
    if (errorCode(error) !== ASSET_NOT_FOUND) {
      throw assetFailure(localizedText($r('app.string.text_failed_to_delete_webdav_password')), error)
    }
  }
}

// 取出并删除按仓库编号保存的旧记录，含旧版重置时暂存的凭据。
async function takeLegacySecret(repoId: string): Promise<string> {
  const id = repoId.trim()
  if (!id) return ''
  const password = await readSecret(legacyAlias(id, 'password'))
  await removeSecret(legacyAlias(id, 'password'))
  await removeSecret(legacyAlias(id, 'reset'))
  return password
}

async function credentialKey(url: string, username: string): Promise<string> {
  const server = url.trim()
  const account = username.trim()
  if (!server || !account) return ''
  return await sha256Hex(server + '\n' + account)
}

async function sha256Hex(value: string): Promise<string> {
  try {
    const digest = cryptoFramework.createMd('SHA256')
    await digest.update({ data: toBytes(value) })
    const bytes = (await digest.digest()).data
    return Array.from(bytes).map((byte: number): string => byte.toString(16).padStart(2, '0')).join('')
  } catch (error) { throw error as Error }
}

function accountAlias(key: string): asset.AssetMap {
  return aliasAttributes(`org-tasks.webdav-account.${key}.v1`)
}

function legacyAlias(repoId: string, purpose: string): asset.AssetMap {
  return aliasAttributes(`org-tasks.webdav.${repoId}.${purpose}.v1`)
}

function aliasAttributes(alias: string): asset.AssetMap {
  const attributes = new Map<asset.Tag, asset.Value>()
  attributes.set(asset.Tag.ALIAS, toBytes(alias))
  return attributes
}

function toBytes(value: string): Uint8Array {
  return util.TextEncoder.create().encodeInto(value)
}

function errorCode(error: Object): number {
  return (error as AssetError).code || 0
}

function assetFailure(action: string, error: Object): Error {
  const code = errorCode(error)
  return new Error(code ? localizedText($r('app.string.text_error_code_2'), String(action), String(code)) : action)
}
