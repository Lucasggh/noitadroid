# Documentação da arquitetura do NoitaDroid

## Visão geral

NoitaDroid é um aplicativo Android nativo que executa uma recompilação estática do executável Windows x86 de Noita
como código nativo ARM64. Não usa emulador, Wine ou Proton. O APK público contém o runtime e as ferramentas de
compilação que o próprio app usa para gerar o código do jogo no dispositivo, a partir de uma instalação GOG compatível
fornecida pelo usuário. O APK de desenvolvimento pode, alternativamente, conter a biblioteca do jogo compilada no PC.

O código do jogo não está no repositório. A compilação precisa de uma cópia legítima do build GOG `20250125-1640`;
os binários do jogo e o FMOD não são distribuídos pelo projeto.

## Estrutura do repositório

| Caminho | Responsabilidade |
|---|---|
| `android/` | Projeto Gradle do app: manifest, recursos, fontes Java, SDL Android Java glue incluído de `.local-deps` durante o build e wrapper Gradle. |
| `runtime/` | Runtime C que emula os serviços Windows usados pelo código recompilado, integra SDL2, LuaJIT, gl4es/GLES, FMOD opcional e inicializa o jogo. Inclui testes C. |
| `tools/` | Análise de PE/instruções, descoberta e lifting de funções, geração de bridges, compilação, testes, perfis, empacotamento e suporte ao jogo. |
| `tools/android/` | Builds Android: dependências nativas, toolchain embarcada, APK público, biblioteca do jogo, testes e interação com dispositivos. |
| `tools/android/toolchain/` | Pequenos programas C que envolvem o linker e o Python embarcados no dispositivo. |
| `tools/android/smoke/` | Programa nativo de smoke test sem código do jogo. |
| `third_party/` | Registro Khronos versionado e submódulo LuaJIT (`third_party/luajit`, branch `v2.1`). |
| `docs/` | Notas de arquitetura, implementação, perfil e testes, incluindo documentação do port. |
| `pyproject.toml`, `uv.lock` | Dependências Python e lockfile; `uv` executa os scripts Python. |
| `android/gradle/`, `android/gradlew*` | Gradle Wrapper para o projeto Android. |

Builds, fontes geradas, objetos, dependências baixadas, SDK/NDK local e dados do jogo ficam fora do controle de versão
em `build/` ou `.local-deps/` (ignorados pelo Git).

## Linguagens, frameworks e ferramentas

- **Java** para atividades, serviço de build, interfaces, preferências e integração JNI.
- **C** para runtime, bridges, testes e código nativo Android.
- **Python 3.13+** (o projeto de ferramentas embarcado usa CPython 3.14) para análise de PE, descoberta, lifting,
  geração de código e orquestração.
- **Kotlin DSL / Gradle**, Android Gradle Plugin 9.4.1, Gradle 9.6.1, Java 17 e Android SDK API 36 para o APK.
- **Android NDK 29.0.14206865**, clang/lld, CMake e Ninja para os binários Android `arm64-v8a`.
- **LuaJIT 2.1**, **SDL2 2.32.10**, **gl4es** (revisão fixada no script de dependências), capstone, pefile e
  innoextract. FMOD Engine 2.01.x é opcional e deve ser obtido pelo usuário.
- **uv**, Make, rsync, Git, clang/lld e utilitários shell para os fluxos de build/recompiler existentes.

## Arquitetura e fluxo em execução

```mermaid
flowchart TD
    U[Usuário abre o app] --> S[SetupActivity]
    S --> C[GameCheck: permissões, arquivos, versão e código nativo]
    C -->|pronto| A[NoitaActivity / SDLActivity]
    C -->|instalador GOG| B[BuildService]
    C -->|código ausente ou incompatível| B
    B --> I[innoextract opcional: extrai instalador]
    B --> D[device_build.py via CPython e toolchain ARM64]
    D --> R[Discover, regsum, lift, compile e link]
    R --> L[files/game/libmain.so e libmain.json]
    L --> A
    A --> N[runtime/android_main.c e runtime/main.c]
    N --> G[Código recompilado + runtime Windows HLE]
    G --> X[SDL2 + gl4es/GLES + LuaJIT + FMOD opcional]
```

### Inicialização e funcionalidades principais

1. `SetupActivity` executa `GameCheck`. O app exige Android API 30 ou superior e acesso a todos os arquivos, verifica os
   arquivos do build GOG, tamanho de `data/data.wak`, hashes de `noita.exe`/`msvcp120.dll` e estado da biblioteca
   nativa.
2. Se necessário, o app localiza e extrai o instalador GOG com `libnd_innoextract.so`. `BuildService` é um serviço em
   primeiro plano, usa wake lock, verifica espaço, registra o progresso e grava o log em
   `/sdcard/noitadroid/build.log` (com fallback no diretório privado do app). O log inclui memória disponível,
   PID/duração dos subprocessos e a última etapa/progresso quando um subprocesso falha.
3. O serviço extrai `toolchain.zip` e `kit.zip` para o armazenamento privado, e inicia `libnd_python.so` com
   `tools/android/device_build.py`. A biblioteca final e seus metadados ficam em `files/game/`. O build conserva o
   trabalho incompleto para retomada e remove o diretório de trabalho depois de sucesso.
4. `NoitaActivity`, derivada de `SDLActivity`, carrega `libmain.so` do APK ou a biblioteca construída no armazenamento
   do app. Inicializa SDL e FMOD opcional, e sobrepõe controles táteis, menu, mapeamento de gamepad e estatísticas.
5. `runtime/android_main.c` configura os caminhos do jogo, saves e logs, encaminha saída para logcat e
   `noitadroid.log`, e chama o launcher em `runtime/main.c`.
6. O runtime mapeia o PE em memória convidada e liga imports Windows a implementações HLE. SDL2, LuaJIT, OpenGL via
   gl4es/GLES e FMOD são providos por bridges nativas; Galaxy, WININET e WS2_32 são stubs offline.

```mermaid
sequenceDiagram
    participant Setup as SetupActivity
    participant Check as GameCheck
    participant Service as BuildService
    participant Python as device_build.py
    participant Runtime as libmain.so
    Setup->>Check: verifica acesso, arquivos e hashes
    Check-->>Setup: pronto ou etapa necessária
    Setup->>Service: solicita build (se necessário)
    Service->>Service: extrai instalador/toolchain/kit
    Service->>Python: executa com game, output e limites de jobs
    Python->>Python: discover → bridges → regsum → lift → compile → link
    Python-->>Service: ND-PROGRESS / ND-DONE ou ND-ERROR
    Setup->>Runtime: inicia SDLActivity quando o jogo está pronto
```

## Módulos principais

### App Android

- `SetupActivity`, `GameCheck`: pré-condições de execução, seleção/localização de arquivos, hash da versão e fluxo de
  instalação/build.
- `BuildService`, `NativeBuild`: orquestração do build em foreground, logs, progresso, cancelamento e estado/extração
  dos artefatos do app.
- `NoitaActivity`, `RestartActivity`, `AppFactory`: atividade SDL, reinício do jogo e carregamento das classes
  SDL/FMOD conforme disponíveis.
- `GameDrawer`, `GameState`, `SaveTransfer`, `FmodImport`: menu durante o jogo, estado de telas, importação/exportação
  de saves e importação do FMOD fornecido pelo usuário.
- `TouchControls`, `TouchOverlay`, `TouchEditor`, `TouchIcons`, `PadMap`, `StatsOverlay`, `Perf`, `Ui`, `Lang`:
  controles táteis configuráveis, ponte de gamepad, estatísticas, preferências de desempenho e componentes/idioma da UI.

### Runtime C

- `main.c`, `rt.c`, `cpu.h`: launcher, mapeamento de PE, chamadas e estado da CPU convidada.
- `proc.c`, `heap.c`, `thread.c`, `sync.c`, `sched.c`: memória, heaps, TLS, threads, sincronização e afinidade.
- `kernel32*.c`, `msvcr120*.c`, `hle.c`, `shlwapi.c`, `shell32.c`, `user32.c`, `wininet.c`, `ws2_32.c`,
  `galaxy.c`: APIs Windows/CRT implementadas ou explicitamente limitadas/stubadas.
- `sdl2.c`, `sdl2_stdlib.c`, `opengl32.c`, `gles.c`, `lua51.c`, `fmod.c`/`fmod_stub.c`: bridges das bibliotecas
  convidadas para SDL2, GL/GLES, LuaJIT e FMOD.
- `android_main.c`: entrypoint Android, argumentos, paths e logs.
- `*_test.c`, `harness.c`, `bench.c`: testes, harness de comparação e benchmarks.

### Ferramentas de recompiler/build

- `tools/pe.py`, `discover.py`, `lift.py`, `regsum.py`, `slots.py`: leitura de PE, descoberta de código x86,
  lifting para C e análises auxiliares.
- `tools/build_all.py`: gera C do host (Linux/macOS), bridges, LuaJIT e binários de desenvolvimento/teste.
- `tools/target.py`: seleciona compilador, flags, bibliotecas e caminhos do alvo `mac`, `linux` ou `android`.
- `tools/gen_sdl.py`, `gen_gl.py`: geram bridges a partir das interfaces/imports.
- `tools/android/build_game.py`: compila e liga a biblioteca Android do jogo já levantado.
- `tools/android/device_build.py`: executa o fluxo completo de geração no dispositivo com progresso, retomada e
  relatório estruturado de falha.
- `tools/android/build_toolchain.py`, `build_app.py`: constroem a toolchain embarcada e empacotam o APK público.
- `tools/android/deps.sh`: obtém e compila SDL2 e gl4es para Android e gl4es para o host Linux.

## Processo de build existente

### APK público (sem código do jogo)

No Linux x86_64, instalar dependências do sistema, SDK API 36, Build Tools 36.0.0, NDK 29.0.14206865 e configurar
`android/local.properties`. Inicializar o submódulo LuaJIT, criar `.local-deps/ndk` apontando para o NDK e executar:

```sh
tools/android/deps.sh
uv run tools/android/build_toolchain.py
uv run tools/android/build_app.py --release
```

`build_toolchain.py` compila clang/lld LLVM 21 para Android, Python Android, capstone, innoextract e auxiliares;
empacota bibliotecas em `jniLibs/arm64-v8a` e headers/sysroot/Python/D8/licenças em assets. A compilação LLVM é
documentada como exigindo cerca de 10 GB e cerca de uma hora em 12 cores. `build_app.py` constrói LuaJIT, monta
`kit.zip`, `toolchain.zip` e `noitadroid.properties` e chama Gradle. O APK vai para `build/android-app/`.

### Uso pelo Windows

Os wrappers em `tools/windows/` dão uma entrada PowerShell para Windows 10/11, mas executam as ferramentas Linux em
WSL2. Instale WSL2/Ubuntu 24.04 e instale os Android command-line tools Linux em
`$HOME/Android/Sdk/cmdline-tools/latest/`; aceite as licenças Android interativamente em WSL:

```powershell
wsl --install -d Ubuntu-24.04
# Após criar o usuário Linux e instalar os command-line tools Linux do Android SDK em WSL:
.\tools\windows\setup.ps1
.\tools\windows\build.ps1 -Mode Public -Release
```

`setup.ps1` instala dependências apt e instala platform-tools/API 36/Build Tools 36.0.0/NDK 29.0.14206865 via
`sdkmanager`, apresenta as licenças para aceite interativo do usuário e configura `android/local.properties`. O wrapper
aponta `ANDROID_NDK_HOME` diretamente ao NDK no SDK WSL, evitando exigir symlink no checkout Windows. Não baixa os
command-line tools do Google; se não encontrar `sdkmanager`, informa onde instalá-los. A saída padrão é `build/windows/`,
com um log por execução. Para alterar a pasta de saída, use
`-OutputDirectory "C:\caminho\de\saida"`; para usar outro checkout, `-Repository "C:\caminho\do\repo"`.
`-SdkDirectory` no setup, quando usado, recebe um caminho Linux dentro do WSL.

Para build de desenvolvimento privado:

```powershell
.\tools\windows\build.ps1 -Mode Game -NoitaDirectory "C:\Games\Noita"
```

O wrapper valida os hashes do build GOG antes de iniciar discovery e compilação. O diretório de saída recebe
`noitadroid-development.apk`; não compartilhe esse APK, pois inclui o código recompilado do jogo. A cada execução, os
scripts existentes preservam seus caches e artefatos intermediários. O wrapper valida o ZIP do APK e confere que
todas as bibliotecas `.so` empacotadas são ELF AArch64. O build nativo Windows fora do WSL continua não suportado.

### APK de desenvolvimento (jogo compilado no computador)

Requer cópia do jogo GOG suportado em `NOITA_DIR`, além das dependências nativas e, opcionalmente, FMOD. O fluxo
documentado é:

```sh
for m in noita msvcp120; do uv run tools/discover.py "$m"; done
uv run tools/build_all.py
uv run tools/android/build_game.py
```

`build_all.py` gera/usa os dados descobertos e C recompilado em `build/`, e compila a versão host. `build_game.py` gera
bridges Android, constrói LuaJIT Android, compila objetos Android, liga `libmain.so`, organiza bibliotecas em
`build/android/jniLibs/arm64-v8a` e, sem `--no-apk`, gera o APK de desenvolvimento em `build/android/noitadroid.apk`.
O app de desenvolvimento inclui código do jogo e não deve ser compartilhado.

### Execução do build no dispositivo

`build_app.py` prepara o pacote distribuível com o kit de ferramentas, sem o jogo. O `BuildService` extrai o pacote e
executa `device_build.py`: valida hashes, descobre funções, gera bridges, calcula resumos de registradores, produz
arquivos C em blocos, compila e liga `libmain.so`. O comando emite `ND-PROGRESS`, `ND-DONE` ou `ND-ERROR`. Saídas
intermediárias são mantidas para retomada; são limpas após build bem-sucedido pelo serviço Android.

## Artefatos e arquivos temporários

- `build/`: C gerado, caches/análises, objetos, libraries e APKs locais.
- `.local-deps/`: NDK linkado, fontes e builds de SDL2/gl4es, toolchain e FMOD do usuário.
- `build/android-app/`: APK público e assets de instalação.
- `build/android/`: APK/bibliotecas de desenvolvimento e caches de compilação Android.
- No dispositivo, `files/toolchain/`, `files/build/` e `files/game/` pertencem ao app; jogo, saves e log de execução
  ficam em `/sdcard/noitadroid/`.
- Logs auxiliares ficam em `build/*.log`, quando o script os gera; log do build no dispositivo fica em
  `/sdcard/noitadroid/build.log`.

## Diagnóstico: riscos e limitações constatados

1. **Build nativo Windows não está implementado.** `tools/target.py` monta caminhos de NDK em
   `toolchains/llvm/prebuilt/linux-x86_64`; `build_toolchain.py` usa os mesmos caminhos. Os fluxos também dependem de
   Bash, `nproc`, `rsync`, Make e scripts shell. Portanto, chamar esses passos diretamente em PowerShell/CMD não é um
   fluxo suportado. WSL2 Linux preserva as premissas atuais sem alterar o alvo Android.
2. **O build no dispositivo é intensivo em memória e espaço.** O README recomenda 8 GB ou mais no aparelho. O serviço
   limita jobs conforme memória livre (estimando até 400 MB por compilação e cerca de 600 MB por worker de lifting,
   além da memória compartilhada); pressão de memória ainda pode provocar encerramento/OOM. A análise não atribui
   falhas específicas a OOM sem log do dispositivo.
3. **Toolchain de compilação tem custo alto.** LLVM é uma compilação de longa duração e requer cerca de 10 GB de
   espaço conforme o script. Compilações de código gerado pelo jogo também têm volume elevado.
4. **Versões são específicas.** A geração é fixada ao Noita GOG `20250125-1640`; a arquitetura nativa aceita é
   `arm64-v8a`; API do SDK, Build Tools, NDK, Gradle e bibliotecas têm versões ou limites definidos em scripts.
   Steam/outras versões não são compatíveis segundo o README.
5. **Dependências locais são necessárias.** LuaJIT é submódulo Git; SDL2/gl4es são obtidos pelo script; SDK/NDK,
   FMOD opcional e dados do jogo não vêm no checkout. O build depende de rede para obter dependências ainda ausentes.
6. **Build reproduzível não equivale a teste no dispositivo.** `build_tests.sh`, `build_smoke.sh` e
   `device_check.sh` cobrem runtime, SDL/GLES e jogo, mas testes completos requerem dispositivo Android e/ou arquivos
   GOG/FMOD.
7. **Diagnóstico de build no dispositivo.** `device_build.py` registra traceback e emite etapa/mensagem `ND-ERROR`.
   Com um worker, `ForkPool.imap_unordered` executa inline e entrega cada bloco assim que termina, evitando acumular
   e serializar de uma vez os grandes fatos de `regsum` em um processo filho. `BuildService` registra memória,
   subprocesso, progresso final e código de saída; um `SIGKILL` fica sinalizado como possível pressão de memória.

## Pontos de atenção para alterações futuras

- Preservar compatibilidade do protocolo `ND-PROGRESS`/`ND-DONE`/`ND-ERROR` com `BuildService`.
- Ao alterar ABI, ponte JNI, flags, headers ou versão do kit, atualizar os mecanismos de invalidação/versão associados.
- Não incluir código/dados Noita nem FMOD redistribuível nos APKs públicos ou commits.
- Validar ELF/ABI `arm64-v8a`, dependências dinâmicas, alinhamento de páginas de 16 KB e testes em aparelho ao mexer
  no runtime ou NDK.
- Manter cache e outputs fora do Git; não apagar trabalho incompleto sem intenção explícita, pois é usado para retomar.
- Manter as versões de NDK/API/Gradle coerentes entre Gradle, `target.py`, scripts de toolchain e instruções.

## Validação desta análise

O checkout analisado não tem o submódulo `third_party/luajit` inicializado nem SDK/NDK configurados. O ambiente
disponível é Linux sem PowerShell, WSL ou dispositivo Android. Assim, a análise identifica as dependências e o fluxo,
mas não constitui evidência de build Android ou Windows bem-sucedida. Nesta implementação, a sintaxe dos scripts shell,
a rejeição de argumento inválido e o whitespace do patch foram verificados; não foi possível executar os wrappers
PowerShell/WSL nem gerar/inspecionar um APK neste ambiente.
