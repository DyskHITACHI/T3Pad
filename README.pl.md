# T3Pad (iPadOS 26 / 27)

[English](README.md) · **Polski**

Pisz kod na iPadzie, sprawdzaj podgląd TSX i przeglądaj zmiany przed wysłaniem ich na GitHub. Tryb iPad Direct działa samodzielnie. Po sparowaniu komputera możesz pracować też na jego plikach.

**Stale rozwijam ten projekt.** [Napisz do mnie na GitHubie](https://github.com/DyskHITACHI/T3Pad/issues/new/choose) po polsku lub angielsku. Podaj wersję, kroki i oczekiwany wynik. Usuń z logów klucze, adresy i dane osobowe. [Luki bezpieczeństwa zgłoś prywatnie](https://github.com/DyskHITACHI/T3Pad/security/advisories/new).

[Wypróbuj licznik](https://dyskhitachi.github.io/T3Pad/?lang=pl) · [Pobierz IPA](https://github.com/DyskHITACHI/T3Pad/releases/latest) · [Plan rozwoju](ROADMAP.md) · [Zadaj pytanie](https://github.com/DyskHITACHI/T3Pad/discussions)

[![Demo licznika w przeglądarce z eksportem App.tsx](docs/demo.jpg)](https://dyskhitachi.github.io/T3Pad/?lang=pl)

**Wypróbuj w przeglądarce.** Wybierz krok 1 lub 5, zmień tytuł i pobierz komponent React. Link do przykładu zawiera tytuł i stan licznika. Nie wpisuj prywatnych danych.

[Opisz pierwszy test na iPadzie](https://github.com/DyskHITACHI/T3Pad/issues/new?template=first-run.yml) · [Zaproponuj kolejny przykład](https://github.com/DyskHITACHI/T3Pad/issues/4)

## Co zrobisz na samym iPadzie?

Załóżmy, że chcesz poprawić komponent React, a laptop został w domu. W T3Pad edytujesz TSX, sprawdzasz efekt w podglądzie i wysyłasz zmiany na gałąź GitHub. Sparuj komputer, gdy potrzebujesz znajdujących się na nim plików lub narzędzi. Zapytania AI trafiają do wybranego dostawcy i mogą być płatne.

**Pierwsza próba.** Przy pustej liście projektów aplikacja tworzy **Starter React + Tailwind**. Zmień nagłówek w **src/App.tsx**, otwórz Live Preview i naciśnij **+ Dodaj krok**. Licznik powinien zmienić się z 2 na 3. Demo w przeglądarce pokazuje ten przykład. Edytor i agent działają w aplikacji na iPadzie.

| Co sprawdzić | Kod i testy |
| --- | --- |
| Droga od pliku do podglądu | [Pliki](T3Pad/Services/Filesystem/WorkspaceManager.swift) · [Podgląd](T3Pad/Resources/preview-harness.html) |
| Wstrzymanie zadania i zapis stanu | [Agent](T3Pad/Services/AI/AgentOrchestrator.swift) · [Punkty kontrolne](T3Pad/Services/AI/AgentCheckpointStore.swift) |
| Przegląd zmian przed commitem | [Synchronizacja](T3Pad/Views/GitHubSyncSheet.swift) · [Klient GitHub](T3Pad/Services/GitHub/GitHubClient.swift) |
| Zakres testów | [Symulacje](Tests/simulation_suite.py) · [Test podglądu](Tests/esbuild_preview_test.mjs) · [CI](https://github.com/DyskHITACHI/T3Pad/actions/workflows/ci.yml) |

**Potencjał.** Nauczyciel mógłby udostępnić klasie projekt do ćwiczeń na iPadach, a opiekun repozytorium sprawdzić poprawkę interfejsu w podróży. Pomogłyby w tym dodatkowe przykłady oraz dokładniejsze testy wznawiania pracy po uśpieniu aplikacji.

| Problem | Co sprawdzić |
| --- | --- |
| IPA się nie otwiera | Wydanie wymaga podpisania. Sprawdź podpis w aplikacji instalującej i [instrukcję](docs/SETUP_GUIDE.md). |
| Pusty podgląd | Uruchom przykład startowy. Sprawdź plik wejściowy, importy i połączenie z siecią dla zewnętrznych bibliotek. |
| Brak połączenia z PC | Sprawdź adres komputera, port i PIN w zaufanej sieci. Na iPadzie localhost oznacza tablet. |
| Błąd 429 lub 503 | Sprawdź limit i dostępność usługi. Przed ponowieniem sprawdź, do którego dostawcy trafi kod. |
| Zadanie zatrzymało się w tle | Otwórz aplikację i sprawdź punkt kontrolny oraz ostatnią zmianę przed ponowieniem zapisu. |

## Główne możliwości

- **Interfejs Apple Liquid Glass (iPadOS 26 / 27)** — natywne `.glassEffect` z fallbackiem do `.ultraThinMaterial`, krawędzie spekularne, dymki Markdown z przyciskiem Kopiuj oraz **3-trybowy układ** (`Tylko Czat 100%` / `2 panele` / `3 panele`) z dolnymi uchwytami zmiany szerokości.
- **Tryb samodzielny `iPad Direct`** — automatyczne działanie bez PC z użyciem kluczy API / tokenów OAuth zapisanych wyłącznie w **Apple Keychain**, pełną obsługą **`thoughtSignature`** w pętli narzędziowej Gemini/Antigravity, automatycznym ładowaniem `AGENTS.md`, `CLAUDE.md` i `PROJECT_CONTEXT.md` oraz narzędziem `github_commit_and_push`.
- **Wielodostawcowe AI + Auto-Failover 429/503** — presety dla Google Gemini, OpenAI, Anthropic Claude, OpenRouter Free (`HTTP-Referer`, `X-Title: T3Pad`), NVIDIA NIM, Mistral i endpointów OpenAI-compatible; live cache katalogu modeli (`Application Support/model_catalog_cache.json`) oraz fallback JSON dla modeli bez natywnego `tools`.
- **Pasek statusu na żywo (`LiveAgentStatusBar`)** — zegar odliczający sekundy, historia kroków, **Pauza / Wznów**, natychmiastowe **Zakończ**, ochrona `BGContinuedProcessingTask` i powiadomienia `.timeSensitive`.
- **Opcjonalny mostek PC (`bridge/t3pad_bridge.py`)** — parowanie 6-cyfrowym kodem PIN + stałoczasowa weryfikacja Bearer (`hmac.compare_digest`), synchronizacja wątków, plików, `Git Diff`, statystyk Usage i transport HTTP JSON-RPC.
- **Podgląd Live (`esbuild-wasm`)** — wbudowany serwer `127.0.0.1:8080` + wtyczka VFS kompilująca TSX/React/CSS w urządzeniu z hot-reloadem i CSP (`wasm-unsafe-eval`, `blob:`).
- **Pulpit PC i lokalny emulator `v86` offline** — sterowanie dotykowe przez `scripts/pc_remote_desktop_server.py` (z opcjonalnym `noVNC`) oraz offline'owy emulator x86 `v86` WebAssembly (`64–512 MB` RAM, FreeDOS / KolibriOS / Windows 95–98, katalog `V86Exchange`).
- **Dashboard Usage (3 środowiska)** — `PC`, `iPad Direct` i `Łącznie + Limity` z opcjonalną synchronizacją przez prywatny GitHub Gist lub iCloud KVS.

## Instalacja (SideStore / AltStore / LiveContainer)

1. Dodaj źródło OTA w **SideStore -> Sources**:
   `https://raw.githubusercontent.com/DyskHITACHI/T3Pad/main/source.json`
2. Zainstaluj **T3Pad** (bundle ID `com.t3pad.app`) lub pobierz **`T3Pad-unsigned.ipa`** z [GitHub Releases](https://github.com/DyskHITACHI/T3Pad/releases/latest).
3. Jeśli chcesz używać mostka PC, uruchom `python bridge/t3pad_bridge.py --host 0.0.0.0 --port 8787` (lub `.\bridge\start_bridge.ps1`) i wpisz w ustawieniach T3Pad adres swojego hosta LAN/Tailscale (np. `http://192.0.2.10:8787`) oraz 6-cyfrowy PIN. **Nie wystawiaj mostka bezpośrednio do publicznego internetu** — używaj Tailscale/WireGuard.

## Testy

```bash
python3 scripts/verify_t3pad.py
npm --prefix Tests install --no-save esbuild-wasm
node Tests/esbuild_preview_test.mjs
```

Pełna dokumentacja techniczna: [docs/SETUP_GUIDE.md](docs/SETUP_GUIDE.md), [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [SECURITY.md](SECURITY.md), [CONTRIBUTING.md](CONTRIBUTING.md).

## Licencja

[MIT License](LICENSE).
