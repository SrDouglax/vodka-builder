# 🐧 VODKA Builder for Linux

Missing the Linux ZIP in the [latest VODKA release](https://github.com/skuza-oss/vodka/releases/latest)? **Build it with one command.** This unofficial script builds the native launcher and bundles it with the matching Windows runtime and shaders from [skuza’s VODKA project](https://github.com/skuza-oss/vodka).

Open a terminal in the folder where you want the ZIP. Run as a regular user on **x86-64 Linux** with Bash and curl.

```bash
curl -fsSL https://raw.githubusercontent.com/SrDouglax/vodka-builder/main/linux/quick-build.sh | bash
```

[Review the script](linux/quick-build.sh) before running it. It checks build dependencies and asks before using `sudo` to install missing packages on Ubuntu, Debian, Fedora or Arch. Rust, Node and pnpm stay in your user cache.

The script fetches the latest stable source tag from the original project, verifies the runtime checksum and build ID, then compiles the launcher. It saves **`vodka-vX.Y.Z-linux-x86_64.zip`** and a SHA-256 checksum in the current folder. Existing files are preserved.

**Size guide** · On Zorin OS 18.2, v0.7.6 produced a 21 MiB ZIP, used 62 MiB extracted and kept 2.6 GiB of build cache. Allow extra space for temporary files.

## Run VODKA

Extract the ZIP into a new folder on a Linux filesystem. Open `vodka-launcher` inside `vodka/` and select **System → Check setup**.

Linux support is experimental. You need your own game files, Vulkan and either Proton with umu or a configured Wine prefix. See the [Linux setup guide](https://github.com/skuza-oss/vodka/blob/main/linux/README.md) for the shader compiler and game settings.

<details>
<summary>Build options and logs</summary>

- Set `VODKA_VERSION=v0.7.6` to choose a compatible release.
- Set `CARGO_BUILD_JOBS=2` to reduce CPU use. The default is up to four jobs.
- Set `NO_COLOR=1` for plain text.
- Each run prints its log path under `${XDG_CACHE_HOME:-$HOME/.cache}/vodka-build`.

When piping from curl, put these settings directly before `bash`. You can also [download the script](https://raw.githubusercontent.com/SrDouglax/vodka-builder/main/linux/quick-build.sh) and run it locally.

```bash
VODKA_VERSION=v0.7.6 CARGO_BUILD_JOBS=2 bash quick-build.sh
```

</details>
