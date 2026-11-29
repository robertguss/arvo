## Reversible workspace snapshot and 1-click restore manager for Arvo Studio.
module StudioCheckpoints
expose BackupFileEntry(..),
CheckpointManifest(..),
create_checkpoint,
list_checkpoints,
restore_checkpoint
use Json
use StudioModels

## Maps one backup blob index under `.arvo/studio/checkpoints/<id>/files/` to its workspace path.
struct BackupFileEntry
  idx: Int
  path: Text
end

## Full manifest stored alongside backed-up file blobs for one checkpoint.
struct CheckpointManifest
  entry: StudioModels.CheckpointEntry
  backups: List(BackupFileEntry)
end

fn index_path() : Text
  ".arvo/studio/checkpoints/index.json"
end

fn manifest_path(id: Text) : Text
  ".arvo/studio/checkpoints/#{id}/manifest.json"
end

fn backup_blob_path(id: Text, idx: Int) : Text
  ".arvo/studio/checkpoints/#{id}/files/#{idx}.bak"
end

## Lists recorded workspace checkpoints, newest first.
fn list_checkpoints(rf: ReadFiles) : List(StudioModels.CheckpointEntry)
  return [] if not rf.exists?(index_path())
  case rf.read_text(index_path())
    Error(_): []
    Ok(raw):
      case Json.decode[List(StudioModels.CheckpointEntry)](raw.bytes)
        Ok(items): items
        Error(_): []
      end
  end
end

fn unique_safe_paths(paths: List(Text)) : Result(List(Text), Text)
  var seen = {}
  var out = []
  for raw in paths
    norm = StudioModels.normalize_rel_path(raw)
    if not StudioModels.is_safe_workspace_path?(norm)
      return Error("refusing unsafe workspace path '#{raw}'")
    end
    if seen.get(norm) is None
      seen = seen.set(norm, true)
      out = out.append(norm)
    end
  end
  Ok(out)
end

## Captures existing file bytes for `target_paths` and tracks new paths for 1-click undo.
fn create_checkpoint(
  files: Files,
  clock: Clock,
  label: Text,
  target_paths: List(Text)
) : Result(StudioModels.CheckpointEntry, Text)
  clean_paths = try unique_safe_paths(target_paths)
  existing_idx = list_checkpoints(files.read_only)
  ms = StudioModels.epoch_ms(clock)
  seq = existing_idx.size + 1
  id = "cp_#{ms}_#{seq}"

  var backups = []
  var touched = []
  var created = []
  var next_i = 0

  for p in clean_paths
    if files.read_only.exists?(p)
      data = try files.read_bytes(p).map_error(fn(e) "failed reading '#{p}' for checkpoint: #{e}" end)
      blob_p = backup_blob_path(id, next_i)
      _mk = try StudioModels.ensure_parent_dir(files, blob_p)
      _wb = try files.write_bytes(blob_p, data).map_error(
        fn(e) "failed writing checkpoint blob: #{e}" end
      )
      backups = backups.append(BackupFileEntry(idx: next_i, path: p))
      touched = touched.append(p)
      next_i += 1
    else
      created = created.append(p)
    end
  end

  entry = StudioModels.CheckpointEntry(
    id: id,
    created_at: clock.now.to_text,
    label: label.trim,
    touched_paths: touched,
    created_paths: created
  )
  manifest = CheckpointManifest(entry: entry, backups: backups)
  mpath = manifest_path(id)
  _mk_m = try StudioModels.ensure_parent_dir(files, mpath)
  _wm = try files.write_text(mpath, "#{Json.encode_pretty(manifest)}\n").map_error(
    fn(e) "failed writing checkpoint manifest: #{e}" end
  )

  updated = [entry].concat(existing_idx).take(100)
  _mk_i = try StudioModels.ensure_parent_dir(files, index_path())
  _wi = try files.write_text(index_path(), "#{Json.encode_pretty(updated)}\n").map_error(
    fn(e) "failed updating checkpoint index: #{e}" end
  )
  Ok(entry)
end

## Restores all backed-up files from `checkpoint_id` and removes files created after it.
fn restore_checkpoint(files: Files, checkpoint_id: Text) : Result(
  StudioModels.CheckpointEntry,
  Text
)
  cid = checkpoint_id.trim
  return Error("invalid checkpoint ID '#{checkpoint_id}'") if not StudioModels.valid_checkpoint_id?(cid)
  mpath = manifest_path(cid)
  if not files.read_only.exists?(mpath)
    return Error("checkpoint '#{cid}' does not exist")
  end
  raw = try files.read_text(mpath).map_error(fn(e) "failed reading manifest: #{e}" end)
  manifest = try Json.decode[CheckpointManifest](raw.bytes)
    .map_error(fn(e) "corrupt checkpoint manifest: #{e}" end)

  for b in manifest.backups
    if not StudioModels.is_safe_workspace_path?(b.path)
      return Error("unsafe path in checkpoint manifest: '#{b.path}'")
    end
    blob_p = backup_blob_path(cid, b.idx)
    data = try files.read_bytes(blob_p).map_error(fn(e) "missing backup blob '#{blob_p}': #{e}" end)
    _mk = try StudioModels.ensure_parent_dir(files, b.path)
    _wb = try files.write_bytes(b.path, data).map_error(fn(e) "failed restoring '#{b.path}': #{e}" end)
  end

  for cp in manifest.entry.created_paths
    if not StudioModels.is_safe_workspace_path?(cp)
      return Error("unsafe created path in checkpoint manifest: '#{cp}'")
    end
    if files.read_only.exists?(cp)
      _rm = try files.remove(cp).map_error(fn(e) "failed removing '#{cp}': #{e}" end)
    end
  end

  Ok(manifest.entry)
end

test "StudioCheckpoints backs up, restores modified files, and deletes newly created files"
  files = Files.in_memory({
    "main.mo": "module Main\nv1 = 1\n"
  })
  t0 = Time.parse("2026-11-29T00:00:00Z") or stop "t0"
  clock = Clock.fixed(t0)

  assert create_checkpoint(files, clock, "edit main", ["main.mo", "routes.mo"]) is Ok(cp)
  assert cp.touched_paths == ["main.mo"]
  assert cp.created_paths == ["routes.mo"]

  assert files.write_text("main.mo", "module Main\nv2 = 2\n") is Ok(_)
  assert files.write_text("routes.mo", "module Routes\n") is Ok(_)

  assert restore_checkpoint(files, cp.id) is Ok(res)
  assert res.id == cp.id
  assert files.read_text("main.mo") == Ok("module Main\nv1 = 1\n")
  assert not files.exists?("routes.mo")
  assert list_checkpoints(files.read_only).size == 1
end
