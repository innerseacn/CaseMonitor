# ADR-0001：Lock Policy 的「显示」与「动手」是两个问题

日期：2026-12-06
状态：已接受

## 背景

锁状态判断原本散在六处（`isUnlocked`、`isLocked`、聚合、回滚条件、
`lockAll` 的过滤、`unlockAll` 的过滤），而且口径不一致：

- 显示用 `(mode & 0o500) == 0o500`（可读性）；
- `unlockAll` 用 `mode != 0o700` 直接比 `st_mode` —— `st_mode` 带着
  `S_IFDIR`（`0o040700`），所以永远不等于 `0o700`：每次解锁都对每个目录重复
  `chmod`；
- `lockAll` 用 `!isLocked`（可读性取反），于是 `0o600` 这种「没有执行位但仍有
  读位」的目录被认为已锁定，永远不会被补成 `0o000`。

改动权限的判定和给用户看的判定其实是两个问题，凑成一个谓词就必然有一边错。

## 决策

`LockPolicy` 一处定义，两套谓词：

- `isReadable(_:)` / `matches(_:_:)` —— 显示口径：`(mode & 0o500) == 0o500`，
  只看 r/x 位。
- `needsWrite(_:_:)` —— 动手口径：`mode & 0o777` 与 `permissions(for: target)`
  不完全相等就要补。

两者都只读 `FolderEntry`，不做 IO；`POSIXFolderLock.converge` 用 `needsWrite`
决定是否 `chmod`，`MenuPresentation` 用 `matches` 决定文案。

## 后果

- `0o600` 显示为「已锁定」，但仍会被补成 `0o000`：界面说的和手上做的可以有
  细微差别，这是有意的，不是 bug。
- 新增状态（比如「只读」目标态）时必须同时回答这两个问题，少答一个就会重现
  上面的错。
- 比较一律先 `& 0o777`，把文件类型位排除在外。
