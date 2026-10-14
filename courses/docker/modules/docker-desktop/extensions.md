---
id: extensions
title: Extensions
summary: "A Docker extension is an image that adds a tab to Docker Desktop, and may also run containers in its VM and copy programs onto your machine. See what an extension can do on your machine, turn extensions on and off, install from the Marketplace or the CLI, take a real extension apart, build and validate your own, and give a team a private marketplace of approved extensions."
minutes: 18
objectives:
  - Explain the three parts of an extension and the access each one has
  - Turn extensions on, limit them to the Marketplace, and install, update and remove one from the CLI
  - Read an extension's metadata.json and labels, and validate your own before building it
  - Build a private marketplace with extension-admin, and know where its files go
sources:
  - title: Docker Extensions
    url: https://docs.docker.com/extensions/
  - title: Settings and feedback for Docker Extensions
    url: https://docs.docker.com/extensions/settings-feedback/
  - title: Non-marketplace extensions
    url: https://docs.docker.com/extensions/non-marketplace/
  - title: Extension architecture
    url: https://docs.docker.com/extensions/extensions-sdk/architecture/
  - title: Extension metadata
    url: https://docs.docker.com/extensions/extensions-sdk/architecture/metadata/
  - title: Extension image labels
    url: https://docs.docker.com/extensions/extensions-sdk/extensions/labels/
  - title: Test and debug
    url: https://docs.docker.com/extensions/extensions-sdk/dev/test-debug/
  - title: Configure a private marketplace for extensions
    url: https://docs.docker.com/extensions/private-marketplace/
resources:
  - title: Extensions SDK quickstart
    url: https://docs.docker.com/extensions/extensions-sdk/quickstart/
    kind: guide
    note: "docker extension init's React and Go template, built and installed step by step."
  - title: Extension security
    url: https://docs.docker.com/extensions/extensions-sdk/architecture/security/
    kind: docs
    note: "What an installed extension can reach on your machine."
  - title: "Disk usage, the extension taken apart in this lesson"
    url: https://hub.docker.com/extensions/docker/disk-usage-extension
    kind: tool
    note: "Its listing on Docker Hub. The source repository docker/disk-usage-extension is no longer published, so the lesson reads the extension out of its image instead."
---

## What an extension is

An extension is an image that Docker Desktop installs as a new tab in its dashboard. It can have up to three parts, and needs at least one:

- **A frontend**: a web page, from plain HTML to a React app, shown in the tab. Docker Desktop extracts it from the image when it installs the extension. It is started fresh every time you open the tab and stopped, with any processes it started, when you leave it. Through the Extensions SDK, a JavaScript library, it runs `docker` commands, talks to the backend and runs the extension's programs on your machine.
- **A backend**: one or more containers in Docker Desktop's VM, for work that must outlive the tab, such as a long-running process, a database of its own, or state the tab picks up when it reopens. Docker Desktop runs them as a Compose project, and the frontend reaches the first service through a socket or named pipe, not a port, so it can never collide with another program's port.
- **Executables**: programs or scripts that Docker Desktop copies from the image onto your machine, such as a matching `kubectl`, which the frontend then runs.

That makes extensions powerful and risky. The docs say it plainly: extensions run with the same permissions as the user running Docker Desktop. They can run any Docker command, including containers that mount your folders, run their programs, which can run anything else you can, and read and write your files. Docker reviews extensions submitted to the Marketplace, but that review is not a full security audit, and extensions installed from the CLI are not reviewed at all. Install only extensions from publishers you trust.

## Turn extensions on and off

Extensions are off by default, and the CLI says so when you try one:

```console
$ docker extension ls
extensions disabled in settings, select 'enable Docker extensions' if you want to use them
$ echo $?
1
```

**Settings > Extensions** has three options:

| Setting | Effect |
| --- | --- |
| **Enable Docker Extensions** | Turns the feature on or off. Enabling it costs no CPU or memory; only the extensions you install use resources. |
| **Allow only extensions distributed through the Docker Marketplace** | Blocks `docker extension install` of anything not listed in the Marketplace. Clear it to install your own. |
| **Show Docker Extensions system containers** | Shows extensions' backend containers in the dashboard and `docker ps`, which hide them by default. |

An organization owner can turn extensions off for everyone by setting `"extensionsEnabled"` to `false` in `settings-store.json`, or with Settings Management; see [[engine-hardening]] for how a locked setting works.

## Install, update and remove

In the dashboard, the **Extensions** tab opens the Marketplace on **Browse**. Extensions marked **Reviewed** were checked by Docker's team; **Not reviewed** ones were published by their developers through automated checks. Sort by **Recently added**, **Most installed** or name, filter by **Content** or **Categories**, and select **Install**. The **Manage** tab lists what you installed and shows **Update** when a new version is out. Uninstalling does not delete an extension's volumes; remove those yourself.

The CLI does the same, for any extension image, including ones not in the Marketplace:

```console
$ docker extension --help

Usage:  docker extension [OPTIONS] COMMAND

Manages Docker extensions

Options:
      --socket string   The Desktop extension manager socket

Management Commands:
  dev             Extension development helpers

Commands:
  init            Create a new Docker Extension based on a template.
  install         Install a Docker extension with the specified image
  ls              List installed Docker extensions
  rm              Remove a Docker extension
  share           Generate a link to share the extension.
  update          Remove and re-install a Docker extension
  validate        Validate an extension image or metadata file
  version         Print the client and server versions

Run 'docker extension COMMAND --help' for more information on a command.
```

- **`install IMAGE[:TAG]`** installs an extension from its image; `-f` or `--force` skips the confirmation.
- **`update`** removes and reinstalls it. For an extension installed from the CLI, give the new tag: after `docker extension install john/my-extension:0.0.1`, run `docker extension update john/my-extension:0.0.2`. `-f` skips the confirmation.
- **`rm EXTENSION`** removes it; `uninstall` and `remove` are aliases.
- **`share IMAGE:[TAG]`** prints nothing to a registry: it "generate[s] a URL to distribute an extension. Clicking on this link will display the extension in Docker Desktop, allowing an easy install" (from the help). The extension still has to be pushed somewhere Desktop can pull it from; `share` only produces the link that opens Desktop at it.
- **`ls`** lists installed extensions. The docs show its columns:

```console
$ docker extension ls
ID                  PROVIDER            VERSION             UI                    VM                  HOST
john/my-extension   John                latest              1 tab(My-Extension)   Running(1)          -
```

`UI` is the tab it adds, `VM` its backend containers, one running here, and `HOST` the programs it copied to your machine, none here. An extension installed from the CLI shows an `UNPUBLISHED` label in the dashboard.

- **`share IMAGE:[TAG]`** prints a link that opens Docker Desktop on the extension's preview page, with an **Install** button, like a Marketplace listing.

`share`, `init` and the other commands that talk to Docker Desktop fail the same way as `ls` while extensions are off. `validate` of a file works either way.

## Take a real extension apart

Docker's Disk Usage extension is small enough to read in full. Its index, without pulling it:

```console
$ docker buildx imagetools inspect docker/disk-usage-extension:0.2.8
Name:      docker.io/docker/disk-usage-extension:0.2.8
MediaType: application/vnd.oci.image.index.v1+json
Digest:    sha256:6a2c129e53f5360af352d775b5b390a0fe9d36a3e76e9da01dc8b9f4cfe2d43c
           
Manifests: 
  Name:        docker.io/docker/disk-usage-extension:0.2.8@sha256:7b7a893282c611d125a7c78fdf631b2dfc3f5e1bdca6383966aecce1e08e2d06
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/amd64
               
  Name:        docker.io/docker/disk-usage-extension:0.2.8@sha256:07af01581b7ab72b89e353f13483a6e8fd1e511f710de3206206672414eeec9c
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/arm64
               
  Name:        docker.io/docker/disk-usage-extension:0.2.8@sha256:323f379c7a346da7090b4c271a184a563892cd8e33a3f1ed5cd04e87505f526b
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    unknown/unknown
  Annotations: 
    vnd.docker.reference.digest: sha256:7b7a893282c611d125a7c78fdf631b2dfc3f5e1bdca6383966aecce1e08e2d06
    vnd.docker.reference.type:   attestation-manifest
```

It is built for `linux/amd64` and `linux/arm64`, which the docs recommend as a minimum: Docker Desktop pulls the image for your machine's architecture and cannot install an extension without one. The third manifest is its attestations, as in [[supply-chain-security]]. The files inside, listed with `crane export`, which streams an image's file system as a tar without Docker, run in the sandbox image:

```console
$ crane export --platform linux/arm64 docker/disk-usage-extension:0.2.8 - > /x.tar
$ tar -tvf /x.tar
drwxr-xr-x 0/0         0 2023-08-31 14:37:57 ui
-rw-r--r-- 0/0       221 2023-08-31 14:37:57 ui/asset-manifest.json
-rw-r--r-- 0/0      3870 2023-08-31 14:37:14 ui/favicon.ico
-rw-r--r-- 0/0       242 2023-08-31 14:37:57 ui/index.html
drwxr-xr-x 0/0         0 2023-08-31 14:37:57 ui/static
drwxr-xr-x 0/0         0 2023-08-31 14:37:57 ui/static/js
-rw-r--r-- 0/0    568437 2023-08-31 14:37:57 ui/static/js/main.f54a68c7.js
-rw-r--r-- 0/0      1721 2023-08-31 14:37:57 ui/static/js/main.f54a68c7.js.LICENSE.txt
-rw-r--r-- 0/0   2239317 2023-08-31 14:37:57 ui/static/js/main.f54a68c7.js.map
-rw-r--r-- 0/0      1798 2023-08-31 14:36:32 hard-drive.svg
-rw-r--r-- 0/0       150 2023-08-31 14:36:32 metadata.json
$ tar -xOf /x.tar metadata.json
{
  "icon": "hard-drive.svg",
  "ui": {
    "dashboard-tab": {
      "title": "Disk usage",
      "src": "index.html",
      "root": "ui"
    }
  }
}
```

No shell, no operating system: just a built React app in `ui/`, an icon and `metadata.json`. There is no `vm` or `host` section, so it has no backend and copies nothing to your machine; the tab does everything by running `docker` commands through the SDK. `crane config` prints the image's configuration, and `jq` picks its entrypoint, command and label names:

```console
$ crane config --platform linux/arm64 docker/disk-usage-extension:0.2.8 | jq -r '.config | {Entrypoint, Cmd}, (.Labels | keys[])'
{
  "Entrypoint": null,
  "Cmd": null
}
com.docker.desktop.extension.api.version
com.docker.desktop.extension.icon
com.docker.extension.additional-urls
com.docker.extension.changelog
com.docker.extension.detailed-description
com.docker.extension.publisher-url
com.docker.extension.screenshots
org.opencontainers.image.description
org.opencontainers.image.revision
org.opencontainers.image.source
org.opencontainers.image.title
org.opencontainers.image.vendor
```

There is no entrypoint or command: the image is never run as a container, only unpacked.

## metadata.json

Every extension image has `metadata.json` at the root of its file system. It has an `icon`, which is required, and optional `ui`, `vm` and `host` sections:

- **`ui.dashboard-tab`** adds the tab: `title` is its name in the menu, `root` the folder of the web app in the image, and `src` the page to load from it.
- **`vm`** defines the backend with either `image` or `composefile`. `"image": "${DESKTOP_PLUGIN_IMAGE}"` runs the extension's own image as the backend, and Docker Desktop writes a Compose file for it. `"composefile": "compose.yaml"` points to a Compose file in the image, for volumes, capabilities or more than one service; its services can use `${DESKTOP_PLUGIN_IMAGE}` too. `exposes.socket` names the socket the backend listens on.
- **`host.binaries`** lists the files to copy to the host, by operating system: `darwin`, `windows` and `linux`, each with the `path` of the file in the image.

`docker extension validate` checks a file against the metadata's JSON schema before you build anything:

```console
$ cat bad.json
{
  "ui": {
    "dashboard-tab": {
      "title": "Hello",
      "src": "index.html"
    }
  },
  "vm": {}
}
$ docker extension validate bad.json
The extension metadata file is not valid. see errors: 
- (root): icon is required
- ui.dashboard-tab: root is required
invalid extension metadata file
$ echo $?
1
```

The schema needs `icon` at the root and `root` in the tab; an empty `vm` object passes the schema. With a backend and executables:

```console
$ cat full.json
{
  "icon": "docker.svg",
  "ui": {
    "dashboard-tab": { "title": "Hello", "root": "/ui", "src": "index.html" }
  },
  "vm": {
    "composefile": "compose.yaml",
    "exposes": { "socket": "hello.sock" }
  },
  "host": {
    "binaries": [
      {
        "darwin": [{ "path": "/darwin/hello" }],
        "linux": [{ "path": "/linux/hello" }],
        "windows": [{ "path": "/windows/hello.exe" }]
      }
    ]
  }
}
$ docker extension validate full.json
The extension metadata file is valid
$ echo $?
0
```

A field the schema does not know is refused. Here `vm` has an `image` and a made-up `command`:

```console
$ docker extension validate typo.json
The extension metadata file is not valid. see errors: 
- vm: Additional property command is not allowed
invalid extension metadata file
$ echo $?
1
```

Given an image instead of a file, `validate` also checks the labels. Its flags:

```console
$ docker extension validate --help

Usage:  docker extension validate [IMAGE | metadata.json]

Validate an extension image or metadata file

Options:
  -a, --auto-resolve-tag             Use the greatest semver tag
                                     available in the DockerHub
                                     repository (overrides the tag
                                     specified, if any)
  -e, --errors-only                  Only outputs validation errors (no
                                     log or debug messages). Can't be set
                                     alongside verbose flag.
  -s, --sdk-compatibility            Validate the extension is compatible
                                     with the SDK version (requires
                                     having Docker Desktop running)
  -i, --validate-install-uninstall   Validate the installation and
                                     uninstallation process
  -v, --verbose                      Show a more verbose output
```

## Labels

The Marketplace page of an extension is built from its image labels. Without the required ones, Docker Desktop considers the extension invalid and does not list it:

| Label | Required | Holds |
| --- | --- | --- |
| `org.opencontainers.image.title` | yes | The name shown in Docker Desktop. |
| `org.opencontainers.image.description` | yes | A one-line description. |
| `org.opencontainers.image.vendor` | yes | The publisher. |
| `com.docker.desktop.extension.api.version` | yes | The SDK versions it works with, as semver, such as `>= 0.2.3`. |
| `com.docker.desktop.extension.icon` | yes | The icon's URL: .svg, .png or .jpg. |
| `com.docker.extension.screenshots` | yes | A JSON array of `{"alt", "url"}`; 2400x1600 pixels is recommended. |
| `com.docker.extension.detailed-description` | yes | Text or HTML for the details page. |
| `com.docker.extension.publisher-url` | yes | The publisher's website. |
| `com.docker.extension.changelog` | yes | Text or HTML with this version's changes only. |
| `com.docker.extension.additional-urls` | no | A JSON array of `{"title", "url"}`, such as docs, support, terms and privacy. |
| `com.docker.extension.account-info` | no | `required` when a SaaS account is needed. |
| `com.docker.extension.categories` | no | Marketplace categories, comma-separated, such as `utility-tools` or `kubernetes,security`. |

Disk Usage has every required label, plus the optional `additional-urls`, as an empty array, and OCI `revision` and `source` labels.

## Build one

The smallest extension is a tab. In the sandbox's node1, with the `metadata.json` from above, a `docker.svg` icon and a `ui/index.html` that prints a heading:

```dockerfile
FROM scratch
LABEL org.opencontainers.image.title="Hello" \
      org.opencontainers.image.description="A tab that says hello." \
      org.opencontainers.image.vendor="Example Org" \
      com.docker.desktop.extension.api.version=">= 0.2.3" \
      com.docker.desktop.extension.icon="https://example.com/docker.svg" \
      com.docker.extension.screenshots='[{"alt":"The tab","url":"https://example.com/tab.png"}]' \
      com.docker.extension.detailed-description="<p>Shows one page.</p>" \
      com.docker.extension.publisher-url="https://example.com" \
      com.docker.extension.changelog="<p>First release.</p>" \
      com.docker.extension.categories="utility-tools"
COPY metadata.json docker.svg /
COPY ui /ui
```

```console
$ docker extension validate metadata.json
The extension metadata file is valid
$ docker build -q -t example/hello-extension:0.1.0 .
sha256:3dea0e89849d0845226537b6fba0e8b83b7da61bee1930566307092834e7660c
$ docker image inspect --format "{{json .Config.Labels}}" example/hello-extension:0.1.0 | python3 -m json.tool
{
    "com.docker.desktop.extension.api.version": ">= 0.2.3",
    "com.docker.desktop.extension.icon": "https://example.com/docker.svg",
    "com.docker.extension.categories": "utility-tools",
    "com.docker.extension.changelog": "<p>First release.</p>",
    "com.docker.extension.detailed-description": "<p>Shows one page.</p>",
    "com.docker.extension.publisher-url": "https://example.com",
    "com.docker.extension.screenshots": "[{\"alt\":\"The tab\",\"url\":\"https://example.com/tab.png\"}]",
    "org.opencontainers.image.description": "A tab that says hello.",
    "org.opencontainers.image.title": "Hello",
    "org.opencontainers.image.vendor": "Example Org"
}
$ docker image ls example/hello-extension
IMAGE                           ID             DISK USAGE   CONTENT SIZE   EXTRA
example/hello-extension:0.1.0   3dea0e89849d       29.6kB         4.98kB
```

The `validate` line ran on the Mac, where the Desktop CLI is; the build ran in node1. The whole extension is 4.98 kB of content. On a machine with extensions enabled and **Allow only extensions distributed through the Docker Marketplace** cleared, `docker extension install example/hello-extension:0.1.0` adds a **Hello** tab. To publish it, build for both architectures with `docker buildx build --push --platform=linux/amd64,linux/arm64 --tag=<you>/hello-extension:0.1.0 .`, as in [[multi-platform-and-cache]]. A real project usually starts from `docker extension init my-extension`, which asks for a title and a Hub repository and generates a React frontend, a Go backend listening on a socket with a `/hello` endpoint, a Dockerfile with every label, and a Makefile whose `push-extension` target builds both platforms; it needs Node.js and Go.

While developing, three `dev` commands help:

- `docker extension dev debug <extension>` opens Chrome DevTools each time you open its tab. In an installed extension's tab, the key sequence up, up, down, down, left, right, left, right, p, d, t also opens DevTools.
- `docker extension dev ui-source <extension> http://localhost:3000` loads the tab from your development server, such as `npm run dev`, so a change shows without a rebuild; close and reopen the dashboard to see it.
- `docker extension dev reset <extension>` undoes both.

Marketplace submissions are through a GitHub issue that runs the same validation automatically. At the time of writing, the docs say new submissions are paused while Docker reviews Marketplace security, while updates to existing extensions and private marketplaces continue. Docker Desktop caches the Marketplace list for 12 hours.

## A private marketplace

An organization can replace the public Marketplace with a list of approved extensions, for developers who are not administrators of their machines. `extension-admin`, shipped with Docker Desktop, builds it:

```console
$ /Applications/Docker.app/Contents/Resources/bin/extension-admin --help
extension-admin is a tool to manage extensions features proposed in Docker Desktop

Usage:
  extension-admin [command]

Available Commands:
  apply       Apply a private marketplace configuration to Docker Desktop
  generate    Generate marketplace content from a list of extensions
  help        Help about any command
  init        Create default admin-settings file and extensions input file

Flags:
  -h, --help   help for extension-admin

Use "extension-admin [command] --help" for more information about a command.
$ mkdir mkt && cd mkt
$ /Applications/Docker.app/Contents/Resources/bin/extension-admin init
admin-settings.json file created.
extensions.txt file created.
$ cat admin-settings.json
{
  "configurationFileVersion": 2,
  "extensionsPrivateMarketplace": {
    "value": true,
    "locked": true
  },
  "onlyMarketplaceExtensions": {
    "value": true,
    "locked": true
  },
  "extensionsPrivateMarketplaceAdminContactURL": {
    "value": "",
    "locked": true
  }
}
```

On Windows, `extension-admin` is in `resources\bin` of the install folder, and on Linux at `/opt/docker-desktop/extension-admin`. Each setting has a `value` and `locked`, which stops developers from changing it:

- **`extensionsPrivateMarketplace`** makes Docker Desktop show your list instead of the public Marketplace.
- **`onlyMarketplaceExtensions`** blocks `docker extension install` of anything else. Teams that develop extensions need it unlocked.
- **`extensionsPrivateMarketplaceAdminContactURL`** is a link, `https://` or `mailto:`, for requesting an extension; empty shows none.
- **`extensionsEnabled`**, which the docs also describe, is not in the generated file; add it to turn extensions on or off for everyone.

If the organization manages settings in the Admin Console, delete `admin-settings.json` and set the same settings there. The generated `extensions.txt` is a commented template:

```console
$ cat extensions.txt
# Users will need to be logged in with their business license so that the private marketplace feature is activated.
#
# List your extensions here, one extension image per line.
# Extensions images can be public hub images, private hub images or images on other registries.
# Optionally specify a version tag in order to pin extension versions. Latest semver tag will be used by default.
#
# docker/disk-usage-extension
# myorg/my-extension-image
# myorg/my-other-extension-image:1.0.0
```

One line per image, `org/repo:tag`; without a tag, the latest semver tag is used, and developers can only install the version you list. Images can be public or private on Docker Hub, or in another registry, where developers need to be signed in with pull access. The file does not end with a newline, so `echo 'docker/disk-usage-extension:0.2.8' >> extensions.txt` joins the image to the last comment line, where it is ignored, and `generate` then reports `0 extensions`. Start with a newline, or edit the file:

```console
$ printf '\ndocker/disk-usage-extension:0.2.8\n' >> extensions.txt
$ /Applications/Docker.app/Contents/Resources/bin/extension-admin generate
Generated extension-marketplace/marketplace.json with 1 extensions
extensions loaded from extension-marketplace/marketplace.json: &{Extensions:[docker/disk-usage-extension:0.2.8]}
1 extensions to fetch data from: [docker/disk-usage-extension:0.2.8]
waiting for 1 goroutines to complete...
spinning goroutine for repo docker/disk-usage-extension:0.2.8
extension docker/disk-usage-extension not found in the local dir, setting creation time to "2026-09-28 21:22:59.094115 +0000 UTC"
goroutine for repo docker/disk-usage-extension:0.2.8 took 9.119440459s
closing channel...
docker_disk-usage-extension
1 out of 1 extensions updated
[docker/disk-usage-extension]
0 out of 1 extensions failed
0 out of 1 extensions skipped
program execution took 10.590562125s
Generated extension-marketplace/marketplace.json with 1 extensions
$ cat extension-marketplace/marketplace.json
{
  "extensions": [
    "docker/disk-usage-extension"
  ]
}
$ ls extension-marketplace/docker_disk-usage-extension
docker-extension-screenshots_s3_amazonaws_com
docker-extension-screenshots_s3_us-east-1_amazonaws_com
metadata.json
$ find extension-marketplace/docker_disk-usage-extension/docker-extension-screenshots_s3_amazonaws_com -type f
…/disk-usage-extension/2-reclaim-popup.png
…/disk-usage-extension/1-disk-usage.png
…/disk-usage-extension/3-space-reclaimed.png
```

The `find` output is shortened to the part after the folder name.

`generate` read the image's index and labels from Docker Hub, without pulling the image: the host's image count was the same before and after. It downloaded the screenshots and, into the second folder, the icon, so developers' machines need no access to the public Marketplace. Its `metadata.json` holds the labels and the image's details:

```console
$ python3 -m json.tool extension-marketplace/docker_disk-usage-extension/metadata.json
{
    "CreatedTime": "2026-09-28T21:22:59.094115Z",
    "PublisherBadge": "",
    "LatestVersion": {
        "Tag": "0.2.8",
        "ManifestListDigest": "sha256:6a2c129e53f5360af352d775b5b390a0fe9d36a3e76e9da01dc8b9f4cfe2d43c",
        "Platforms": [
            {
                "OS": "linux",
                "Arch": "amd64",
                "Size": 774418,
                "Created": "2023-08-31T14:37:58.858649353Z"
            },
            {
                "OS": "linux",
                "Arch": "arm64",
                "Size": 774418,
                "Created": "2023-08-31T14:37:58.858649353Z"
            }
        ],
        "Labels": {
            "com.docker.desktop.extension.api.version": ">= 0.2.3",
            "com.docker.desktop.extension.icon": "file:///Library/Application Support/com.docker.docker/extension-marketplace/docker_disk-usage-extension/docker-extension-screenshots_s3_us-east-1_amazonaws_com/disk-usage-extension/hard-drive.svg",
…
            "org.opencontainers.image.title": "Disk Usage",
            "org.opencontainers.image.vendor": "Docker Inc."
        }
    },
    "PreviousVersions": []
}
```

`ManifestListDigest` is the index digest `imagetools inspect` printed. The image URLs now point to `file:///Library/Application Support/com.docker.docker/extension-marketplace/…`, where the folder must be on a developer's Mac. `generate --help` also has `-e` for another list file, `-o` for another output folder, `--timeout` and `--no-desktop-proxy`.

The last two steps change Docker Desktop's configuration, so they are not run here:

1. **Test**: `sudo extension-admin apply` copies `admin-settings.json` and `extension-marketplace/` to Docker Desktop's configuration folder: `/Library/Application Support/com.docker.docker` on Mac, `C:\ProgramData\DockerDesktop` on Windows, run as administrator, and `/usr/share/docker-desktop` on Linux. Quit and reopen Docker Desktop and sign in; the **Extensions** tab lists only your extensions.
2. **Distribute** the same files to those folders on every developer's machine with device management software such as Jamf, and enforce sign-in, since the private marketplace applies only to signed-in users with a business subscription.

```quiz
id: ext-parts
question: "An extension's metadata.json has only an `icon` and a `ui` section. What can it do on your machine?"
options:
  - text: "Anything its tab can do through the SDK, including running docker commands that mount your files"
    correct: true
  - "Only display a web page; without vm or host it has no access"
  - "Nothing until an administrator approves it"
  - "Only read the list of containers"
explain: "The frontend runs docker commands through the SDK with your permissions. A docker run with a bind mount reaches your files, so even a tab-only extension needs a publisher you trust."
```

```quiz
id: ext-install-blocked
question: "`docker extension install example/hello-extension:0.1.0` is refused on a machine where extensions are enabled. Which setting is the likely cause?"
options:
  - text: "Allow only extensions distributed through the Docker Marketplace"
    correct: true
  - "Show Docker Extensions system containers"
  - "Use containerd for pulling and storing images"
  - "Enable Docker Debug by default"
explain: "With that option on, or onlyMarketplaceExtensions locked to true, only Marketplace extensions can be installed."
```

```quiz
id: ext-generate-zero
question: "You appended your extension to extensions.txt with `echo … >> extensions.txt`, and `extension-admin generate` reports 0 extensions. Why?"
options:
  - text: "The file ends without a newline, so your line was joined to the last comment"
    correct: true
  - "generate needs sudo"
  - "The image must be pulled first"
  - "Extensions are disabled in settings"
explain: "The generated extensions.txt ends in a comment with no newline. Start your text with one, or edit the file."
```

```command
id: ext-validate
question: "Check the file metadata.json in the current folder against the extension schema, printing only errors."
accept:
  - docker extension validate -e metadata.json
  - docker extension validate --errors-only metadata.json
  - docker extension validate metadata.json -e
  - docker extension validate metadata.json --errors-only
pattern: '^docker extension validate ((-e|--errors-only) metadata\.json|metadata\.json (-e|--errors-only))$'
placeholder: docker extension validate …
```

## Practice

```checklist
id: extensions-on-your-machine
title: Extensions on your machine
intro: "On the machine that runs Docker Desktop. Enabling extensions changes a setting; turn it back off when you finish if it was off."
items:
  - id: settings
    text: "Open Settings > Extensions and note the three options' state; run `docker extension ls`."
  - id: validate
    text: "Write a metadata.json for a tab, break it twice, and read each error from `docker extension validate`."
  - id: inspect
    text: "Run `docker buildx imagetools inspect` on an extension from the Marketplace and find its platforms."
  - id: build
    text: "Build the Hello extension from this lesson in the sandbox and read its labels with `docker image inspect`."
  - id: private
    text: "In an empty folder, run `extension-admin init`, list one extension, run `generate`, and read marketplace.json. Do not run `apply`."
```

```mistakes Common mistakes
- **Trusting an extension because it is in the Marketplace.** Review is not a security audit, and every extension runs with your permissions.
- **Forgetting an extension's volumes.** Uninstalling leaves them; remove them yourself.
- **Leaving out a required label.** The extension is invalid and never listed.
- **Building for one architecture.** Users on the other one cannot install it.
- **Appending to extensions.txt with echo.** The file has no final newline, so the line joins a comment.
- **Running `extension-admin apply` to try it on a shared machine.** It replaces Docker Desktop's configuration for every user of that machine.
```
