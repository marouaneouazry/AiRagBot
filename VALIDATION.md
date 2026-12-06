# Rapport de validation EMSI Assistant

## Vérifications effectuées

| Domaine | Vérification | Résultat |
| --- | --- | --- |
| Dépendances | `flutter pub get`, `python -m pip check`, compilation des modules Python | Terminé sans dépendances cassées. |
| Analyse Flutter | `flutter analyze --no-pub` sur Flutter 3.50 et Dart 3.14 | Aucun problème. |
| Tests Flutter | Tests des formulaires, de la configuration, du Drawer, du sélecteur, du rendu Markdown, des thèmes et du décodage NDJSON | Huit tests exécutés sur Windows avec le moteur de test Flutter. Les réponses Auth et le catalogue sont contrôlés par les fixtures de test. |
| Compilation du web | `flutter build web --no-pub` | Compilation réussie. |
| Compilation Android | `flutter build apk --debug --no-pub` | Compilation réussie. APK généré dans `build/app/outputs/flutter-apk/app-debug.apk`. |
| Streaming dans Edge | `BrowserClient` de `package:http` compilé pour le web, requête à FastAPI et annulation après six fragments | Fragments reçus au fil du flux, réponse partielle enregistrée et prérequête CORS validée. |
| FastAPI | Processus local au port 8080, `/docs`, `/health`, `/models` | Swagger répond 200. Ollama, `embeddinggemma` et ChromaDB accessibles. La clé Gemini est absente et la disponibilité le reflète. |
| Erreurs fournisseurs | Classification locale d’erreurs SDK Gemini simulées | Les cas 401, 403, 404, 429 et 504 donnent les messages et codes attendus. Le quota réel reste à vérifier. |
| Rejet Gemini réel | Catalogue Google interrogé via le SDK avec une clé volontairement invalide | Google a répondu 400 `INVALID_ARGUMENT`. FastAPI a converti ce rejet en statut 503 et message de clé ou d’accès refusé. Un premier essai a expiré. |
| Authentification API | `POST /chat` sans jeton, accès croisé aux pages et suppression | 401 sans jeton. Les accès croisés ont été refusés par les vérifications de propriété avec un double de test Supabase. |
| SQL Supabase | Deux applications du schéma dans PostgreSQL via PGlite, avec deux identités JWT simulées | RLS vérifiée sur les quatre tables, accès anonyme refusé, titre automatique, suppression en cascade et régénération sans doublon. |
| Ollama | JSON avec index Chroma vide, rejet d’un modèle hors catalogue, flux progressif | Génération réelle avec `llama3.2`. Modèle hors catalogue rejeté. |
| Import local | Import multipart de `cours_fastapi.pdf`, lecture du statut, aperçu JPEG, réimport, suppression | PDF indexé avec `embeddinggemma` et ChromaDB. Le réimport réutilise la même référence. Les vecteurs ont été supprimés avec le document. |
| RAG textuel | Question sur `cours_fastapi.pdf` avec Ollama | Réponse issue du PDF et citation vérifiée de sa page 1 sur les essais positifs. |
| RAG en deux langues | Une question anglaise et une question française sur le même PDF français | Anglais et français obtenus respectivement, avec page 1 citée dans les deux réponses. |
| Information absente | Demande d’un numéro de support technique absent du PDF de cours | Ollama a signalé l’absence et n’a donné aucun numéro de téléphone. Le modèle a toutefois cité des passages secondaires et a émis une hypothèse technique sans preuve documentaire. |
| Extraction de tableau | PDF de test contenant des lignes vectorielles, des en-têtes et deux lignes de données | PyMuPDF a extrait la structure Markdown et identifié le contenu graphique sur la page 1. |
| Arrêt du flux | Requête HTTP réelle, déconnexion après six fragments, puis relance | Réponse partielle enregistrée comme interrompue dans la fixture. Nouvelle génération réussie. |

Les mesures ci-dessous correspondent à quelques requêtes locales avec les mêmes modèles que l’application. Le double de test remplace le transport PostgREST pour ces essais. Ollama, le PDF de cours, PyMuPDF, les embeddings et ChromaDB sont réels. Les durées varient notamment lors du chargement des modèles et selon le nombre de fragments.

| Essai Ollama | Avant premier fragment | Durée totale | Observation |
| --- | ---: | ---: | --- |
| Chat normal JSON, index vide | 10,141 s | 17,282 s | Réponse générale sur les codes HTTP. |
| Chat normal en streaming | 0,625 s | 6,375 s | 31 fragments. |
| RAG PDF en JSON | 15,125 s | 23,844 s | Définition de FastAPI avec citation de la page 1. |
| RAG PDF en streaming | 6,578 s | 34,110 s | 107 fragments avec source de la page 1. |
| RAG PDF, question anglaise | 1,328 s | 8,953 s | Réponse anglaise corrigée et source de la page 1 conservée. |
| RAG PDF, question française | 21,422 s | 31,094 s | Réponse française avec source de la page 1. |
| Arrêt en HTTP réel | 0,859 s | 1,766 s avant l’arrêt | 32 caractères partiels enregistrés. |
| Arrêt depuis Edge | 28,008 s | 29,025 s avant l’arrêt | Six fragments reçus à des instants distincts. |

Sur des essais intermédiaires, Llama a parfois repris la langue du PDF ou omis une citation. Le backend détecte désormais les écarts de langue suffisamment nets et demande au même modèle une traduction en conservant les références validées. Une vérification supplémentaire peut associer des passages sélectionnés par le fournisseur lorsque la réponse initiale ne cite aucun identifiant valide. Les labels inconnus ne deviennent jamais des sources. Le premier fragment mesuré provient de la génération initiale et la durée totale englobe les éventuelles vérifications.

Avec `embeddinggemma` déjà chargé, quatre fragments du PDF de cours ont pris 1,265 s dans un appel groupé et 1,328 s en quatre appels successifs. Ollama a indiqué 9 ms de chargement pour le lot chaud. L’essai situe le coût mesuré dans le traitement des embeddings plutôt que dans le rechargement du modèle. Le traitement par lots et le maintien temporaire en mémoire évitent des requêtes et des chargements supplémentaires.

Sur Android, Flutter 3.50 a exigé Android Gradle Plugin 9.1.1. Le cache incrémental Kotlin échouait avec les plugins dans le cache Pub du lecteur C: et le projet sur D:. Après la mise à jour du plugin, la désactivation de ce cache et l’installation des composants SDK requis par Gradle, l’APK de débogage a été compilé avec succès.

## Scénarios restant à exécuter

| Prérequis | Vérifications |
| --- | --- |
| Appliquer le schéma au projet Supabase et configurer ses valeurs publiques | Inscription et confirmation réelles, identifiants valides et invalides, persistance de session et du thème, profil, historique complet et déconnexion avec ce projet. |
| Ajouter une clé Gemini autorisée | Catalogue de ce projet, chat et streaming Gemini, analyse multimodale, quota réel, changement de fournisseur et panne Ollama. |
| Fournir le PDF de la brochure officielle EMSI | Import depuis Flutter, trois questions du contrôle avec les deux fournisseurs, contrôle visuel des vraies pages et comparaison des durées. Le dépôt contient des PDF de cours. |
| Fournir un appareil Android ou un émulateur | Validation du sélecteur natif, de la session et du streaming sur l’appareil. |
| Installer Visual Studio avec la charge C++ ou disposer d’un hôte approprié | Compilation et exécution Windows. La compilation iOS, macOS et Linux nécessite les hôtes et chaînes correspondants. |
| Environnement de tests Flutter dans le navigateur | La suite `flutter test --platform chrome` a atteint la limite de trois minutes dans l’iframe de test sous Edge. Le test réseau avec le client Dart web est passé indépendamment. |

## Inventaire

| Action | Fichiers |
| --- | --- |
| Créés · Backend | `ollama_backend/.env.example`, `ollama_backend/requirements.txt`, `ollama_backend/config.py`, `ollama_backend/schemas.py`, `ollama_backend/services/__init__.py`, `ollama_backend/services/auth_service.py`, `chat_service.py`, `document_service.py`, `embedding_service.py`, `errors.py`, `gemini_service.py`, `llm_service.py`, `ollama_service.py`, `rag_service.py`. |
| Créés · Flutter | `lib/config.dart`, `lib/theme.dart`, `lib/models/chat_models.dart`, `lib/services/auth_service.dart`, `chat_api.dart`, `chat_controller.dart`, `conversation_service.dart`, `lib/Screens/workspace_pages.dart`. |
| Créés · Schéma et rapport | `supabase_schema.sql`, `VALIDATION.md`. |
| Modifiés · Application | `lib/main.dart`, `lib/Screens/home.page.dart`, `login.page.dart`, `register.page.dart`, `ai_chat.page.dart`, `pubspec.yaml`, `pubspec.lock`, `test/widget_test.dart`. |
| Modifiés · Backend et documentation | `ollama_backend/main.py`, `ollama_backend/index_documents.py`, `.gitignore`, `README.md`. |
| Modifiés · Plateformes | `android/settings.gradle.kts`, `android/gradle.properties`, `android/app/src/main/AndroidManifest.xml`, `ios/Runner/Info.plist`, `macos/Runner/DebugProfile.entitlements`, `macos/Runner/Release.entitlements`, `web/index.html`, `web/manifest.json`, `windows/runner/main.cpp`, `linux/runner/my_application.cc` et les fichiers d’enregistrement de plugins générés par Flutter. |
| Supprimés | Entrées et routes historiques non utilisées, ainsi que le contenu de démonstration dans les écrans remplacés. Les PDF de cours et l’ancien index local ont été conservés. |

