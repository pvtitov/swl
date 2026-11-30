# AwlViewModel requirements

These describe the **desired** behaviour of `ui/viewmodel/AwlViewModel`. Tests in `AwlViewModelTests` are written against this spec, and a test is allowed to fail until production code catches up. Each test name maps to a requirement ID.

**Scope:** authentication, restoring the session after a restart (S1–S3), *my* wish list, and adding a friend (F1).
**Out of scope for now:** the rest of friends (loading friends and their wish lists, `wishListByFriendFlow` contents), avatar (`avatarUrlFlow`) and error reporting. The ViewModel exposes no error state, so failures only show up as `isLoading = false` plus the state described below.

**"Loading cycle"** means `isLoadingFlow` becomes `true` synchronously when the action is called and is `false` once the action finishes, whether it succeeds or fails.

## Auth

| ID | Given / When | Then |
|----|--------------|------|
| A1 | logged out; login succeeds | `isAuthorized = true`; loading cycle |
| A2 | logged out; login fails | `isAuthorized = false`; loading cycle |
| A3 | logged in; logout succeeds | `isAuthorized = false`; loading cycle |
| A4 | logged in; remote logout fails | still logged in (`isAuthorized = true`), local data kept, like a failed login leaves you logged out; loading cycle |
| A5 | logged in with a loaded list; logout | `myWishListFlow` is empty. After logging in again, loading shows the **remote** list, not the previous session's cache |

## Session after a restart

| ID | Given / When | Then |
|----|--------------|------|
| S1 | signed in with my wish list and a friend saved locally; the process dies; a new ViewModel starts over the same local storage | `isAuthorized = true` without calling login; `myWishListFlow` and `friendListFlow` show the saved data; the remote data source is **not** called at all |
| S2 | signed in with local data; logout succeeds; the process dies; a new ViewModel starts over the same local storage | `isAuthorized = false`; `myWishListFlow` is empty |
| S3 | signed in with local data; remote logout fails; the process dies; a new ViewModel starts over the same local storage | `isAuthorized = true` with the saved data: the restart agrees with what the UI showed |

## Load my wish list

| ID | Given / When | Then |
|----|--------------|------|
| L1 | logged in, empty local cache, remote has a list | `myWishListFlow` = remote list; loading cycle |
| L2 | logged in, local cache has a list | `myWishListFlow` = cached list; remote **not** downloaded (cache-first) |
| L3 | logged in, empty cache, remote download fails | `myWishListFlow` = empty; loading cycle |
| L4 | logged out | no-op: `isLoading` stays `false`, list unchanged, no remote calls |

## Change my wish list (add / edit / delete)

Applies to all three actions unless a row says otherwise.

| ID | Given / When | Then |
|----|--------------|------|
| W1 | add succeeds | wish appended; `myWishListFlow` updates **without** calling `loadMyWishList()`; full new list uploaded to Drive; loading cycle |
| W2 | add before the list was ever loaded (empty cache, remote has a list) | result = remote list + new wish, and that is uploaded |
| W3 | edit succeeds | wish replaced at the **same position**; list updates; uploaded; loading cycle |
| W4 | delete succeeds | wish removed; list updates; uploaded; loading cycle |
| W5 | Drive upload fails after a change | `myWishListFlow` **keeps** the local change (optimistic); loading cycle |
| W6 | edit/delete a wish that isn't in the list | list unchanged; nothing uploaded; loading cycle |
| W7 | two identical wishes; edit/delete one | exactly one is affected (the first occurrence); the other stays |

## Friends

| ID | Given / When | Then |
|----|--------------|------|
| F1 | logged in, no friends yet; `saveFriend(name, shareToken)` | `friendListFlow` contains the friend with `login` = the entered share token, **without** a manual reload; `wishListByFriendFlow` has one entry per friend (index-aligned) |

## Behaviour already decided, deliberately not tested

- Login and logout failures are silent (no error flow exists). If an error flow is added later, A2 and A4 must also assert the emitted error.
- Add/edit/delete while logged out is unspecified for now.
- Whether a blank title is valid is unspecified for now (today a `null` title becomes `""`).
