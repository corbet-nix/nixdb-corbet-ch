# nixdb

`nixdb` declares the database tier of a NixOS fleet. It catalogues the operators and engines that
run as Kubernetes workloads, the tooling that connects to them from inside the cluster, and every
database client a person installs on a host, on both Nix and Arch-family systems.

The repository owns no renderer. The cluster module projects catalogue knowledge into
[nixk3s](https://github.com/corbet-nix/nixk3s-corbet-ch)'s app grammar and its shared
catalogue-consumer factory, and a [nixidy](https://github.com/arnarg/nixidy) environment renders the
result. The host side is plain option data plus two backends: a NixOS module that installs packages,
and a policy module that publishes pacman, AUR and nixpkgs name lists for a host's own reconciler.

## What it contains

- `lib/engines.nix` — the cluster catalogue in three groups: `operators` (software that reconciles
  instances of an engine; currently `cnpg`), `engines` (the databases themselves: `postgres`,
  `mariadb`, `mongo`, `arcadedb`) and `tooling` (software that connects to the engines rather than
  being one: `whodb`, `chartdb`). Each entry carries container ports, container-internal state
  paths, environment, entrypoint arguments, probe shape and timing, idleability, and a note.
- `lib/clients.nix` — the host catalogue, ten packages in four groups: `wire` (4), `universal` (2),
  `file` (4) and `operator` (0). Each entry records the pacman name, whether it is AUR-only, the
  nixpkgs attribute (or `null` when none exists), the command it installs, and its group-specific
  field.
- `modules/cluster.nix` — the declaration surface (`nixdb.operators`, `nixdb.instances`,
  `nixdb.tools`), domain adapters and evaluation-time guards.
- `modules/clients.nix` — the client selection surface and the computed package-name lists. It is
  also the Arch backend.
- `modules/nixos.nix` — the NixOS backend: force-evaluates and installs the selected nixpkgs
  attributes, and warns for stale mappings and unavailable packages.
- `pkgs/pgace/` — the pgEdge ACE (table-diff and table-repair for Spock clusters) release binary
  and the image that carries it into a job pod.
- `pkgs/cpge/image.nix` — the parameterized OCI carrier image recipe for a caller-supplied `cpge`
  package, exporting `lib.cpgeImage`.

## Flake outputs

| Output | Value |
|---|---|
| `nixidyModules.nixdb`, `nixidyModules.default` | `modules/cluster.nix`, the cluster declaration module. Compose it into a nixidy environment alongside `nixk3s.nixidyModules.apps`. |
| `nixosModules.nixdb`, `nixosModules.default` | `modules/nixos.nix`, importing the client policy module and installing the selection. |
| `systemManagerModules.nixdb`, `systemManagerModules.default` | `modules/clients.nix`, the policy-only client module for a system-manager or other non-NixOS host. |
| `lib.clientsPolicy` | `modules/clients.nix` as a module path. |
| `lib.cluster` | Alias of `nixidyModules.nixdb`. |
| `lib.engines` | The evaluated `lib/engines.nix` catalogue. |
| `lib.clients` | The evaluated `lib/clients.nix` catalogue. |
| `lib.cpgeImage` | Parameterized carrier-image builder for a caller-supplied `cpge` package (`pkgs/cpge/image.nix`), defaulting to `corbet/cpge:<cpge.version>`. |
| `packages.x86_64-linux.pgace`, `packages.x86_64-linux.pgace-image` | `pkgs/pgace/`: the pgEdge ACE release binary (pinned by hash and checked against the official image's binary), and the OCI image that carries it into the pod of an ACE job. |
| `checks.clients-eval`, `checks.cluster-eval`, `checks.cluster-render`, `checks.cpge-image`, `checks.pgace-image`, `checks.nixos-eval` | The six checks described below, on `x86_64-linux`. |
| `formatter` | `nixfmt-rfc-style`. |

## Usage

### Cluster plane

The cluster module must be evaluated by a nixidy environment that also imports nixk3s's app grammar.
When `nixdb.clusterPlatform.origin` is used, import nixk3s's addressing module as well.

```nix
nixidy.lib.mkEnv {
  inherit pkgs;
  modules = [
    nixk3s.nixidyModules.apps
    nixk3s.nixidyModules.addressing # when origin is set
    nixdb.nixidyModules.default
    ({ ... }: {
      nixdb.clusterPlatform = {
        namespace = "databases";
        project = "data";
      };

      nixdb.operators.pg = {
        operator = "cnpg";
        slot = 33;
        manifests = [ /* the operator's rendered chart objects, as YAML strings */ ];
      };

      nixdb.instances.db-older = {
        engine = "postgres";
        version = "17";
        slot = 34;
        manifests = [ /* a Cluster custom resource, as a YAML string */ ];
      };

      nixdb.instances.sql = {
        engine = "mariadb";
        version = "11.8";
        slot = 35;
        state.data.hostPath = "/srv/databases/mysql";
        credentials = {
          secret = "sql-root";
          key = "rootPassword";
        };
      };

      nixdb.tools.browser = {
        tool = "whodb";
        version = "0.0.0";
        namespace = "browser";
        exposure = "nb";
        slot = 40;
        state.data.hostPath = "/srv/databases/browser";
        envFromSecrets = [ "browser-connections" ];
      };
    })
  ];
}
```

Every namespace, path, Secret name and slot above is an example value. The repository ships none of
them.

### Host plane, NixOS

```nix
{
  imports = [ inputs.nixdb.nixosModules.default ];

  nixdb.clients.wire = [ "psql" "mariadb" ];
  nixdb.clients.file = [ "sqlite" ];
}
```

### Host plane, Arch-family host

On a non-NixOS host, `systemManagerModules.default` computes the lists; the host wires them into its
own reconciler. This module does not assign into another namespace itself.

```nix
{
  imports = [ inputs.nixdb.systemManagerModules.default ];

  nixdb.clients = {
    wire = [ "mongosh" ];
    universal = [ "usql" ];
    file = [ "bbolt" ];
  };

  # In the host's own configuration, where the nixarch namespace exists:
  nixarch.packages.pacman = config.nixdb.clients.archPackages;
  nixarch.packages.aur = config.nixdb.clients.aurPackages;
}
```

## Options

### `nixdb.clients`

Defined in `modules/clients.nix`.

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixdb.clients.wire` | list of one of `psql`, `pgcli`, `mariadb`, `mongosh` | `[]` | Clients that speak exactly one engine's wire protocol. |
| `nixdb.clients.universal` | list of one of `usql`, `rainfrog` | `[]` | Clients that speak several protocols through drivers. |
| `nixdb.clients.file` | list of one of `sqlite`, `sqlcipher`, `bbolt`, `boltbrowser` | `[]` | Clients that open an on-disk database with no server. |
| `nixdb.clients.operator` | list of the empty catalogue | `[]` | Operator control-plane clients. Declared empty on purpose; any selection is refused at evaluation. |
| `nixdb.clients.selected` | list of attribute sets | computed, read-only, internal | Resolved catalogue entries for every selection, in one flat list. |
| `nixdb.clients.archPackages` | list of strings | computed, read-only | Selected pacman names that come from an official Arch repository. |
| `nixdb.clients.aurPackages` | list of strings | computed, read-only | Selected names that must come from the AUR. Never intersects `archPackages`. |
| `nixdb.clients.nixosPackages` | list of strings | computed, read-only | Selected nixpkgs attribute paths; entries whose catalogue `nixpkgs` is `null` are absent. |
| `nixdb.clients.unavailableOnNixos` | list of strings | computed, read-only | Selected catalogue names with no nixpkgs derivation at all. |
| `nixdb.clients.binaries` | attribute set of strings | computed, read-only | Catalogue name to the command actually installed. |

### `nixdb.clusterPlatform`

Defined by the nixk3s consumer factory; this module sets the `project` default.

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixdb.clusterPlatform.namespace` | string | no default set here | Namespace the tier uses. Supplied by the consumer. |
| `nixdb.clusterPlatform.project` | string | `"default"` (set by this module) | nixidy project that rendered Applications belong to. |
| `nixdb.clusterPlatform.origin` | null or string | `null` | Named band-model origin for grammar-rendered workloads. Setting it hands their slots to nixk3s's addressing model. |

### Cluster declarations

Declarations live under `nixdb.operators.<name>`, `nixdb.instances.<name>` and
`nixdb.tools.<name>`. The selector differs per root; the other options below apply to all three
roots unless the table says otherwise.

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixdb.operators.<name>.operator` | catalogue operator key (required) | — | Which operator entry to run; currently only `cnpg`. |
| `nixdb.instances.<name>.engine` | catalogue engine key (required) | — | Which engine entry to run: `postgres`, `mariadb`, `mongo` or `arcadedb`. |
| `nixdb.tools.<name>.tool` | catalogue tool key (required) | — | Which tooling entry to run: `whodb` or `chartdb`. |
| `<root>.<name>.namespace` | string (factory option) | factory default | Destination namespace for this workload. |
| `<root>.<name>.project` | string (factory option) | factory default | nixidy project for this workload. |
| `<root>.<name>.enable` | bool | `true` | Whether to render this workload. |
| `<root>.<name>.createNamespace` | bool | `false` | Whether this workload anchors its namespace. Only a grammar-rendered workload may do so. |
| `<root>.<name>.slot` | null or unsigned integer | `null` | Position in the consumer's ordered identity space. Collisions and operator/instance ordering are refused. |
| `<root>.<name>.exposure` | one of `"internal"`, `"nb"`, `"public"` | `"internal"` | Reachability class, not an address. Reaches an object only for grammar-rendered workloads. |
| `<root>.<name>.scaling` | one of `"always"`, `"scale-to-zero"` | `"always"` | Whether the workload is always present or may idle. Refused unless the catalogue marks the software idleable. |
| `<root>.<name>.wake` | null or one of `"keda"`, `"sablier"` | `null` | Wake front for an idled workload. |
| `<root>.<name>.adopt` | bool | `false` | Whether the grammar takes over objects already present in the cluster; enables server-side apply and diff for that workload. |
| `<root>.<name>.probeBudget` | submodule with `readiness` and `liveness` | `{ }` | Timing overrides for catalogue-defined probes. |
| `<root>.<name>.state` | attribute set of backing submodules | `{ }` | Backing for each directory the catalogue says the software writes. |
| `<root>.<name>.envFromSecrets` | list of strings | `[]` | Existing Secrets loaded wholesale with `envFrom`. |
| `<root>.<name>.env` | attribute set of strings | `{ }` | Extra plain environment merged over the catalogue's. |
| `<root>.<name>.args` | list of strings | `[]` | Arguments appended to the catalogue's entrypoint arguments. |
| `<root>.<name>.image` | null or string | `null` | Whole image reference replacing the catalogue repository plus version. |
| `<root>.<name>.manifests` | list of strings | `[]` | Opaque YAML objects delivered for an operator or a managed instance. Refused on a grammar-rendered workload. |
| `nixdb.instances.<name>.version`, `nixdb.tools.<name>.version` | string | required | The version this declaration runs. Never defaulted. |
| `nixdb.instances.<name>.credentials` | null or submodule `{ secret, key }` | `null` | Root credential by Secret name and key. Refused for an engine whose catalogue entry names no `rootSecretEnv`. |

#### `probeBudget`

Both `probeBudget.readiness` and `probeBudget.liveness` accept the same four fields. `null` keeps the
catalogue's measured value.

| Option | Type | Default | Purpose |
|---|---|---|---|
| `...probeBudget.<probe>.initialDelaySeconds` | null or unsigned integer | `null` | Delay before the first probe. |
| `...probeBudget.<probe>.periodSeconds` | null or positive integer | `null` | Interval between probes. |
| `...probeBudget.<probe>.timeoutSeconds` | null or positive integer | `null` | How long one probe may take. |
| `...probeBudget.<probe>.failureThreshold` | null or positive integer | `null` | Consecutive failures tolerated. |

A budget for a probe the catalogue does not define is refused.

#### `state.<directory>`

Keys are the directory names the catalogue entry declares (`data`, `config`, `backup`, ...). Every
directory the software writes must be backed.

| Option | Type | Default | Purpose |
|---|---|---|---|
| `...state.<directory>.claim` | null or string | `null` | Name of an existing PersistentVolumeClaim. |
| `...state.<directory>.hostPath` | null or string | `null` | Path on the node. Exactly one of `claim` and `hostPath` must be set. |
| `...state.<directory>.hostPathType` | one of `"Directory"`, `"DirectoryOrCreate"` | `"Directory"` | Whether a missing node path is an error or is created. |
| `...state.<directory>.readOnly` | bool | `false` | Mount the directory read-only. |

#### `credentials`

Instances only.

| Option | Type | Default | Purpose |
|---|---|---|---|
| `...credentials.secret` | string | required | Name of an existing Secret holding the root credential. |
| `...credentials.key` | string | required | Key inside that Secret. |

### Computed cluster outputs

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixdb.slots` | attribute set: name to unsigned integer | computed, read-only | Every enabled declaration that claims a slot. |
| `nixdb.operatorCharts` | attribute set: name to `{ repo, name }` | computed, read-only | Upstream Helm chart coordinates for declared operators; never a version. |
| `nixdb.renderedByGrammar` | list of strings | computed (nixk3s factory) | Workloads the app grammar renders. |
| `nixdb.renderedDirectly` | list of strings | computed (nixk3s factory) | Workloads delivered as opaque manifests or references. |
| `nixdb.notRendered` | list of strings | computed (nixk3s factory) | Enabled workloads delivered by something outside this render. |
| `nixdb.clusterSlots` | attribute set: name to unsigned integer | computed (nixk3s factory) | Slot report published to the band model. |

## Catalogues

### Cluster catalogue (`lib/engines.nix`)

Catalogue entries carry no version, image tag, address, namespace or credential value. Images are
repository names only.

| Group | Entry | Key facts |
|---|---|---|
| operator | `cnpg` | CloudNativePG; manages `postgres`; chart coordinates published without a version; not idleable. |
| engine | `postgres` | Managed by `cnpg`; wire protocol `postgres`; port 5432; no state directories of its own. |
| engine | `mariadb` | Self-managed; wire `mysql`; port 3306; state `/var/lib/mysql`; `MARIADB_ROOT_HOST="%"`; root credential in `MARIADB_ROOT_PASSWORD`; TCP readiness probe. |
| engine | `mongo` | Self-managed; wire `mongodb`; port 27017; state `/data/db`; `--bind_ip_all`; no root-credential variable; TCP readiness probe. |
| engine | `arcadedb` | Self-managed; wire `postgres` (a plugin); ports 2480/http, 5432/postgres, 2424/binary; state `data`, `config`, `backup`; root credential in `ROOT_PW`; readiness probe on the `http` port. |
| tooling | `whodb` | Database browser and SQL workspace; port 8080; state `/data`; idleable; no liveness probe. |
| tooling | `chartdb` | Schema visualiser; port 80; no state directories; idleable; HTTP liveness probe on `/`. |

Managed engines (`postgres`) are declared as custom resources in `manifests`; self-managed engines
and tooling are rendered in full by the app grammar.

### Client catalogue (`lib/clients.nix`)

| Group | Entry | pacman | AUR | nixpkgs | Command | Group field |
|---|---|---|---|---|---|---|
| wire | `psql` | `postgresql-libs` | no | `postgresql` | `psql` | speaks `postgres`; also installs server binaries on NixOS |
| wire | `pgcli` | `pgcli` | no | `pgcli` | `pgcli` | speaks `postgres` |
| wire | `mariadb` | `mariadb-clients` | no | `mariadb.client` | `mariadb` (and `mysql`) | speaks `mysql` |
| wire | `mongosh` | `mongosh-bin` | yes | `mongosh` | `mongosh` | speaks `mongodb` |
| universal | `usql` | `usql` | yes | `usql` | `usql` | speaks no single protocol |
| universal | `rainfrog` | `rainfrog` | no | `rainfrog` | `rainfrog` | speaks no single protocol |
| file | `sqlite` | `sqlite` | no | `sqlite-interactive` | `sqlite3` | format `sqlite` |
| file | `sqlcipher` | `sqlcipher` | no | `sqlcipher` | `sqlcipher` | format `sqlcipher` |
| file | `bbolt` | `bbolt` | yes | `null` | `bbolt` | format `boltdb` |
| file | `boltbrowser` | `boltbrowser` | yes | `boltbrowser` | `boltbrowser` | format `boltdb` |

`bbolt` has no nixpkgs derivation: it is absent from `nixdb.clients.nixosPackages`, listed in
`nixdb.clients.unavailableOnNixos`, and the NixOS backend warns and skips it.

## Checks and tests

`nix flake check` runs six checks, all only for `x86_64-linux` (the cluster-render check builds a
real nixidy environment, whose YAML import is import-from-derivation, so a foreign system cannot be
evaluated on an ordinary runner).

- **`clients-eval`** (`checks/clients-eval.nix`) evaluates `modules/clients.nix` through
  `lib.evalModules` and asserts that an empty selection resolves to empty lists on every published
  plane and that a full selection resolves to all ten entries exactly once. It checks that
  `archPackages` and `aurPackages` never intersect and together cover every entry; that the four AUR
  names are on the AUR list; that `bbolt` is absent from `nixosPackages` and present in
  `unavailableOnNixos`; that the non-obvious nixpkgs attributes (`mariadb.client`,
  `sqlite-interactive`) and the non-obvious pacman name (`postgresql-libs`) are the ones published;
  that each group carries its own field and not the other groups'; and that the cluster catalogue
  names no client package. It also asserts that an unknown name is refused by each populated group
  and that the empty `operator` group refuses any selection.
- **`cluster-eval`** (`checks/cluster-eval.nix`) builds nixidy environments from the real app
  grammar and the real cluster module. It asserts that an empty tier defines no app and raises no
  assertion; that a complete control tier renders; that the tier's contribution to the render is
  exactly its declared workloads; that probes, probe budgets, idling, adoption, credentials and
  slots reach the grammar correctly -- all four budget fields are overridden on both probes of the
  idled tool and asserted at the grammar, with the neighbour's catalogue budget asserted untouched;
  and that a tier with an origin reserves the slots of workloads
  the grammar does not render. It then requires each malformed declaration to be refused: a managed
  instance with no operator or no resource, a self-managed engine or tool carrying verbatim objects,
  an operator ordered above its instances, an unbacked or unknown state directory, state with
  neither or both backings, credentials on an engine that reads none, two workloads on one slot, two
  workloads anchoring one namespace, a directly rendered workload anchoring a namespace, an operator
  with nothing delivering it, an engine or operator idled to zero, a probe budget for software with
  no such probe, and factory-only terms (`resources`, `emptyDir`, credential maps). Two refusals
  have their message text asserted by content. It also asserts the four `nixidy.warnings`
  producers in both directions -- an operator that delivers nothing here, and direct-render
  exposure, wake front and slot-without-origin -- firing on the tier that should raise each
  and absent on the empty tier and on grammar-rendered tools, while every warned tier still
  renders. It also asserts catalogue integrity entry by entry -- each entry's `primaryPort` is
  `null` exactly when it declares no ports and otherwise names one of its own, and no engine or
  operator is idleable while both tools are -- and that a disabled tool claims no slot, renders
  nothing and reserves nothing.
- **`cluster-render`** (`checks/cluster-render.nix`) runs `yq-go` over the manifests produced from
  `examples/all/values.nix` and asserts them field by field: image repository plus declared version;
  container and Service ports; mount paths from the catalogue and backings from the declaration;
  `Recreate` strategy and one replica for stateful workloads; the root credential as a
  `secretKeyRef` with no rendered Secret; catalogue probe timing; all four catalogued engines,
  including `mongo` with no root-secret env var rendered and its catalogue `--bind_ip_all` arg
  reaching the container, and a second, claim-backed `mongo` instance (`example-claim`) asserting
  `persistentVolumeClaim.claimName` with no `hostPath` fallback (and, reciprocally, no claim on the
  node-path-backed `example-docs` volume), with the claim-backed instance's mount asserted
  `readOnly` (and its node-path sibling asserted writable) and the node-path instance's declaration
  arg asserted appended after the catalogue's `--bind_ip_all`; the three ports and three directories of `arcadedb`, including its `ROOT_PW` credential as a
  `secretKeyRef` and its `JAVA_OPTS` plain env (carrying the `$(ROOT_PW)` reference) reaching the
  container; `whodb`'s catalogue port 8080 on container and Service; `chartdb`'s Service, container
  port and image; two Postgres rungs as two `Cluster` objects with no Deployment or
  Service; server-side apply and diff on directly rendered Applications and on adopting workloads
  only; namespace anchors with `Prune=false`; exposure and idling labels; no replica count for an
  idled workload; no pinned IP, external IP or node port on any Service; and the two countable
  render reports.
- **`cpge-image`** (`checks/cpge-image.nix`) builds the `corbet/cpge` carrier image against a
  synthetic stub `cpge` derivation and asserts the default and custom `imageName`/`imageTag`
  values at evaluation time. It then unpacks the OCI archive and verifies the manifest repo tag,
  the non-root user and `cpge` entrypoint in the config, and that the layers carry `bin/cpge`
  together with busybox `bin/cp` and `bin/sh`.
- **`nixos-eval`** (`checks/nixos-eval.nix`) evaluates `modules/nixos.nix` offline against a
  lightweight NixOS-surface stub (`environment.systemPackages` and `warnings`). It asserts that an
  empty selection installs nothing and emits no warnings; that a full selection resolves all 9
  packaged derivations against the pinned `nixpkgs`, skips `bbolt` with its unavailable warning,
  emits the `psql` server-binaries warning, and emits zero stale-mapping warnings; that a quiet
  non-server subset installs cleanly with zero warnings; and that a stale/throwing `nixpkgs`
  attribute recovers with a warning while still installing the rest of the selection.
- **`pgace-image`** (`checks/pgace-image.nix`) builds the `corbet/pgace` carrier image against the
  real published `pgace` package — the pinned release build, not a stub — and asserts the
  `imageName`/`imageTag` values plus the package's `pname` and `meta.mainProgram` at evaluation
  time. It then unpacks the OCI archive and verifies the manifest repo tag, the non-root user and
  `ace` entrypoint in the config, and that the layers carry `bin/ace` together with busybox
  `bin/cp` and `bin/sh`. It also verifies the package deliverables: the executable `bin/ace` and
  `LICENSE` file, at the paths the package itself installs.

The checks are invoked by `nix flake check`. CI selects them through `.ci/ccid.toml`: the `verify`
job runs the `native` and `list` selections, and the manually dispatched `heavy` job runs
`all-systems`. `.ci/run-cached.sh` executes the selected checks through the shared ccid runner.

`experiments/verify-package-names.sh [--surface]` is a separate, manually run network check. It
reads names out of `lib/clients.nix` and checks each against archlinux.org's package search API, the
AUR RPC, and a forced nixpkgs attribute; `--surface` additionally realizes each nixpkgs attribute
and lists its `bin/`. It is not part of `nix flake check`.

## Family integration

The flake inputs are:

- `nixpkgs`
- `nixidy` (the renderer used by the checks)
- `nixk3s` (the app grammar and the `mkConsumerModule` factory the cluster module is built from)

No sibling `nix*` repository lists `nixdb` as a flake input. A consumer composes it directly: a
nixidy environment imports `nixidyModules.default` beside nixk3s's grammar, and a NixOS or
system-manager host imports the corresponding host module. `modules/clients.nix` only publishes the
Arch package lists; it does not depend on a `nixarch` input.

## Licence

Outbound licence is `MIT OR Apache-2.0`. See `LICENSE-MIT` and `LICENSE-APACHE`; every source file carries `SPDX-License-Identifier: MIT OR Apache-2.0`.
