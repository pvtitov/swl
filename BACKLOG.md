# Backlog

Task queue for the autonomous loop. Each task's description, acceptance criteria and
working notes are in `backlog/<ID>.md` (click the ID). How the backlog works:
[backlog/README.md](backlog/README.md).

### [T-001](backlog/T-001.md): Provide a build environment for the agent (JDK 17+ and Android SDK)
- Status: done
- Assignee: human
- Depends on: -

### [T-002](backlog/T-002.md): Move dependency declarations to a Gradle version catalog
- Status: done
- Assignee: agent
- Depends on: T-001

### [T-003](backlog/T-003.md): Make dependency versioning consistent
- Status: done
- Assignee: agent
- Depends on: T-002

### [T-005](backlog/T-005.md): Bump the Compose BOM to a release with Compose 1.11.x
- Status: done
- Assignee: agent
- Depends on: T-003

### [T-004](backlog/T-004.md): Migrate navigation to Jetpack Navigation 3
- Status: done
- Assignee: agent
- Depends on: T-005

### [T-006](backlog/T-006.md): Upgrade AGP to 9.1+ and compileSdk to 37 to unblock Compose ≥ 1.12
- Status: proposed
- Assignee: agent
- Depends on: T-004

### [T-007](backlog/T-007.md): Make adding a friend work
- Status: done
- Assignee: agent
- Depends on: -

### [T-008](backlog/T-008.md): Keep the current screen when the activity is recreated
- Status: done
- Assignee: agent
- Depends on: -

### [T-020](backlog/T-020.md): Keep agent builds inside the sandbox
- Status: done
- Assignee: human
- Depends on: -

### [T-021](backlog/T-021.md): Make CI gate merges into master (branch protection)
- Status: todo
- Assignee: human
- Depends on: -

### [T-009](backlog/T-009.md): Fail the build when the Google keys are missing
- Status: done
- Assignee: agent
- Depends on: -

### [T-010](backlog/T-010.md): Remove the unused kotlin-parcelize plugin
- Status: done
- Assignee: agent
- Depends on: -

### [T-015](backlog/T-015.md): Upload wish edits to Google Drive
- Status: done
- Assignee: agent
- Depends on: -

### [T-011](backlog/T-011.md): Survive process death without logging the user out
- Status: done
- Assignee: agent
- Depends on: T-008, T-015

### [T-012](backlog/T-012.md): Support rotation
- Status: todo
- Assignee: agent
- Depends on: T-008

### [T-013](backlog/T-013.md): Give the loop agent a safe, dedicated test device
- Status: todo
- Assignee: human
- Depends on: -

### [T-014](backlog/T-014.md): Compose UI tests for navigation, including a friend's wish list
- Status: todo
- Assignee: agent
- Depends on: T-007, T-013

### [T-016](backlog/T-016.md): Make AwlViewModel pass its ignored requirement tests
- Status: proposed
- Assignee: agent
- Depends on: T-015

### [T-017](backlog/T-017.md): Load friends and their wish lists into the UI
- Status: proposed
- Assignee: agent
- Depends on: T-007

### [T-018](backlog/T-018.md): Show the signed-in user's avatar
- Status: proposed
- Assignee: agent
- Depends on: -

### [T-019](backlog/T-019.md): Migrate the project to Kotlin Multiplatform (shared domain + data)
- Status: proposed
- Assignee: agent
- Depends on: -
