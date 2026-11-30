# Plano de build Windows para NoitaDroid

## Decisão técnica

Implementar a interface de uso em **PowerShell no Windows 10/11**, executando os scripts de build existentes dentro
de uma distribuição Linux no **WSL2**. Isso permite usar Windows Terminal para invocação e logs locais, preservando
Linux x86_64 como host dos scripts atuais.

Uma toolchain Windows nativa não é a primeira opção: `tools/target.py` e
`tools/android/build_toolchain.py` apontam para `prebuilt/linux-x86_64`; `tools/android/deps.sh` e outros fluxos usam
Bash, `nproc`, rsync, Make e convenções de shell. Substituir cada suposição por suporte Windows nativo ampliaria o
escopo e não é necessário para gerar binários Android ARM64. O NDK executado dentro do WSL compila para
`arm64-v8a`, não para Windows.

## Pré-requisitos

- Windows 10 atualizado ou Windows 11, virtualização habilitada e WSL2 funcional.
- Distribuição Ubuntu 24.04 no WSL2 (ou distribuição compatível com os pacotes listados).
- Android SDK instalado dentro do filesystem Linux, com command-line tools e licenças aceitas pelo usuário.
- `platform-tools`, `platforms;android-36`, `build-tools;36.0.0` e `ndk;29.0.14206865`.
- Espaço livre no WSL para fontes, SDK/NDK, caches e artefatos. A etapa LLVM requer aproximadamente 10 GB segundo o
  script existente; adicionar espaço para o SDK, NDK, dependências e builds.
- Para APK de desenvolvimento: cópia local do Noita GOG `20250125-1640`; FMOD Android 2.01.x é opcional.

## Fluxo implementado

1. `tools/windows/setup.ps1` verifica WSL/distribuição; `setup.sh` instala pacotes Linux de build por `apt`, verifica
   `sdkmanager`, solicita aceite interativo de licenças e instala os componentes Android requeridos; grava
   `android/local.properties`. Os command-line tools Linux são pré-requisito provido explicitamente pelo usuário.
2. `tools/windows/build.ps1` converte paths Windows para paths WSL, encaminha o modo e opções à rotina `build.sh` e
   salva o log detalhado em diretório configurável no Windows.
3. A rotina WSL valida Git, submódulo LuaJIT, Java, uv, compiladores, CMake/Ninja, SDK/NDK e paths. Dependências
   necessárias são construídas via `tools/android/deps.sh`.
4. Para APK público, executa a toolchain embarcada e `build_app.py`, mantendo incrementalidade dos downloads/builds.
5. Para APK de desenvolvimento, valida o diretório de jogo, executa discovery, build host da recompiler e
   `build_game.py`, sem incluir FMOD quando não fornecido.
6. Verifica existência/tamanho do artefato e copia o APK ao destino solicitado. Erros de
   subprocesso interrompem o fluxo e ficam registrados, sem serem mascarados.

## Parâmetros previstos

- Diretório do repositório (`-Repository`), para permitir checkouts fora do diretório atual.
- Diretório de saída (`-OutputDirectory`), onde o artefato e o log são copiados.
- Distribuição WSL (`-Distro`).
- Modo do artefato: `-Mode Public` para APK público ou `-Mode Game` para APK de desenvolvimento com jogo.
- Diretório de jogo para o modo de desenvolvimento (`-NoitaDirectory`).
- Opção `-Release` para APK público; o build de desenvolvimento usa a tarefa debug que já existe no projeto.
- Reexecução segura: reusar `.local-deps`/`build` e caches existentes; não limpar outputs sem solicitação.

## Uso

```powershell
.\tools\windows\setup.ps1
.\tools\windows\build.ps1 -Mode Public [-Release] [-OutputDirectory "C:\builds\noitadroid"]
.\tools\windows\build.ps1 -Mode Game -NoitaDirectory "C:\Games\Noita"
```

Antes do setup, instale os command-line tools Linux em `$HOME/Android/Sdk/cmdline-tools/latest/` dentro do WSL. O
setup apresenta os termos de licença do Android para aceite interativo; nenhum aceite automático é realizado.

O fluxo valida dependências, define `ANDROID_NDK_HOME` sem exigir symlink na árvore Windows, constrói SDL2/gl4es se
ausentes, inicializa LuaJIT se necessário, chama os scripts existentes, mantém logs no diretório de saída e valida
integridade do APK e arquitetura AArch64 das bibliotecas incluídas. Erros interrompem a execução com status não zero e
apontam para o log.

## Alternativas e limites

- **WSL2 recomendado:** reutiliza o processo Linux suportado, reduzindo risco de divergência de ABI/flags.
- **Linux nativo:** continua suportado pelo procedimento existente e não depende dos wrappers PowerShell.
- **Build Windows nativo:** possível apenas após adaptar e testar a seleção do NDK host, scripts shell, compilação
  LuaJIT/rsync e chamadas Gradle; não faz parte deste plano inicial.
- **Build no aparelho:** permanece intacto e independente do wrapper Windows. APK público continua permitindo que o
  dispositivo compile o código do jogo.
- **Validação ainda pendente:** o ambiente desta execução não tem PowerShell, WSL, SDK/NDK ou submódulo LuaJIT
  inicializado. A sintaxe dos helpers Bash e alguns erros de argumentos foram verificados, mas a execução real
  em Windows/WSL e a inspeção de artefato ainda precisam ser feitas em máquina Windows configurada.

O primeiro build LLVM pode ser longo e consumir recursos do WSL. Não será configurado limite de memória WSL
automaticamente; o usuário pode ajustar `.wslconfig` conforme memória física e carga do computador.

## Validação exigida

- Verificar sintaxe PowerShell e shell.
- Executar validação de dependências e build em Windows 10/11 + WSL2 (pendente neste ambiente).
- Gerar ao menos APK público e validar o APK/ELF com `apkanalyzer`/`llvm-readelf` ou ferramentas equivalentes.
- Confirmar ABI `arm64-v8a` dos `.so` e presença das bibliotecas/assets esperados.
- Para APK com jogo, usar apenas jogo GOG compatível fornecido pelo usuário e confirmar a biblioteca nativa resultante.
- Registrar comandos, logs, códigos de saída e limitações. Ambiente Linux sem PowerShell/WSL não conta como validação
  Windows.
