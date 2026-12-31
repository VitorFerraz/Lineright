# Third-party notices

Lineright's own code is under the [MIT License](LICENSE). It uses the work below, each under its own licence.

## Inside the app

| Part | Licence |
|---|---|
| [MLX Swift](https://github.com/ml-explore/mlx-swift) and [MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm), © ml-explore | MIT |
| [swift-transformers](https://github.com/huggingface/swift-transformers), [swift-huggingface](https://github.com/huggingface/swift-huggingface), [swift-jinja](https://github.com/huggingface/swift-jinja), © Hugging Face | Apache 2.0 |
| [swift-argument-parser](https://github.com/apple/swift-argument-parser), [swift-asn1](https://github.com/apple/swift-asn1), [swift-collections](https://github.com/apple/swift-collections), [swift-crypto](https://github.com/apple/swift-crypto), [swift-numerics](https://github.com/apple/swift-numerics), © Apple and the project authors | Apache 2.0 |
| [EventSource](https://github.com/mattt/EventSource), © Mattt | MIT |
| [yyjson](https://github.com/ibireme/yyjson), © YaoYuan | MIT |
| [Lucide icons](https://lucide.dev), © Lucide Icons and Contributors | [ISC](design/icons/LICENSE) |

## The checker, downloaded during setup

A separate program that Lineright starts and talks to over a local connection. It is built by [build-engine.sh](App/scripts/build-engine.sh) from two published packages. Its code is not modified; files that only serve other languages are left out.

| Part | Licence | Source code |
|---|---|---|
| [LanguageTool 6.8](https://languagetool.org), © Daniel Naber and the LanguageTool contributors | LGPL 2.1 or later | [v6.8](https://github.com/languagetool-org/languagetool/tree/v6.8) |
| [Eclipse Temurin 17](https://adoptium.net) (OpenJDK), reduced with `jlink` | GPL 2 with the Classpath Exception | [jdk-17.0.21.1+2](https://github.com/adoptium/temurin17-binaries/releases/tag/jdk-17.0.21.1%2B2) |

The source archives of both are attached to the same release as the package. Inside the package, `languagetool/COPYING.txt`, `languagetool/third-party-licenses/` and `java/legal/` hold the full licence texts and the list of the libraries that LanguageTool uses. To use your own LanguageTool instead, run it on port 8081 before opening Lineright.

## The writing model, an optional download

[Gemma 3 4B](https://huggingface.co/mlx-community/gemma-3-text-4b-it-4bit), converted for MLX by the MLX Community and downloaded from Hugging Face. Gemma is provided under and subject to the [Gemma Terms of Use](https://ai.google.dev/gemma/terms), which include a [prohibited use policy](https://ai.google.dev/gemma/prohibited_use_policy). Lineright does not redistribute it.

## The diagram in `docs/`

Made with [Archify 3.5.0](https://github.com/tt-a1i/archify) (Apache 2.0). The pages embed its viewer, the JetBrains Mono and Excalifont fonts (SIL Open Font License 1.1) and icons whose notices are inside the files.

## Names

LanguageTool, Gemma, Java, Mac and macOS belong to their owners. Lineright is an independent project, not made or endorsed by any of them.
