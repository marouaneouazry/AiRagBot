# EMSI Assistant

Application Flutter en anglais pour discuter avec Ollama ou Google Gemini, importer des documents privés et consulter les pages citées. Les modèles reçoivent l’instruction de répondre dans la langue de la dernière question, y compris lorsque les documents sont rédigés dans une autre langue.

## Mise en route

### 1. Supabase

1. Ouvrir le projet Supabase existant ou créer un projet de développement. Dans **SQL Editor**, exécuter [supabase_schema.sql](supabase_schema.sql).
2. Dans **Authentication → Providers**, activer Email. Si la confirmation est activée, configurer **URL Configuration → Site URL** et les URL de redirection autorisées pour la cible de démonstration. Inscrire un utilisateur depuis Flutter et confirmer son email avant de se connecter.
3. Copier l’URL du projet et sa clé **Publishable**. La clé publique historique **anon** fonctionne également. Utiliser cette même paire dans Flutter et FastAPI. Les droits proviennent du jeton de session et des politiques RLS. [Clés Supabase](https://supabase.com/docs/guides/api/api-keys) · [Configuration des redirections](https://supabase.com/docs/guides/auth/redirect-urls)

### 2. Ollama

Depuis un terminal, lancer Ollama puis vérifier que les deux modèles figurent dans `ollama list`.

```powershell
ollama pull llama3.2
ollama pull embeddinggemma
ollama list
```

Si l’application Ollama est arrêtée, lancer `ollama serve` dans un terminal séparé. Le port Ollama par défaut est 11434.

### 3. FastAPI et Gemini

Exécuter les commandes depuis la racine du projet. La version Python utilisée pour les essais est 3.12.

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r ollama_backend/requirements.txt
Copy-Item ollama_backend/.env.example ollama_backend/.env
.\.venv\Scripts\python.exe -m ollama_backend.main
```

Renseigner `SUPABASE_URL` et `SUPABASE_PUBLISHABLE_KEY` dans `ollama_backend/.env` avant le lancement. Sur macOS et Linux, utiliser `.venv/bin/python` et `cp` pour la copie.

Pour activer Gemini, se connecter à **Google AI Studio → Get API key**, choisir ou créer un projet éligible au niveau gratuit, puis mettre la clé créée dans `GEMINI_API_KEY` dans le fichier privé `ollama_backend/.env`. Redémarrer le backend et contrôler `/models` et `/health`. La disponibilité et les limites varient selon le projet et la région. La facturation se gère dans le projet Google utilisé par la clé. [Google AI Studio](https://aistudio.google.com/app/apikey) · [Configuration d’une clé](https://aistudio.google.com/docs/api-key) · [Tarifs Gemini](https://aistudio.google.com/docs/pricing)

| Variable | Valeur initiale | Rôle |
| --- | --- | --- |
| `GEMINI_MODEL` | `gemini-3.6-flash` | Chat Gemini et réponse RAG |
| `GEMINI_LITE_MODEL` | `gemini-3.5-flash-lite` | Option affichée si le catalogue de la clé accepte la génération |
| `GEMINI_VISION_MODEL` | `gemini-3.5-flash-lite` | Analyse d’images de pages PDF |
| `OLLAMA_MODEL` | `llama3.2` | Chat local et réponse RAG |
| `EMBEDDING_MODEL` | `embeddinggemma` | Indexation et recherche vectorielle |

Google documente l’entrée image et PDF pour les deux modèles Gemini configurés. La disponibilité est sondée via le catalogue SDK, sans appel de génération. La présence dans ce catalogue ne garantit pas un quota de génération restant. [Gemini 3.6 Flash](https://aistudio.google.com/docs/models/gemini-3.6-flash) · [Gemini 3.5 Flash-Lite](https://aistudio.google.com/docs/models/gemini-3.5-flash-lite)

### 4. Flutter

Utiliser Flutter 3.50 ou une version compatible avec le SDK Dart déclaré dans `pubspec.yaml`.

```powershell
flutter pub get
flutter run -d chrome --web-port 5173 --dart-define=SUPABASE_URL=https://PROJECT.supabase.co --dart-define=SUPABASE_PUBLISHABLE_KEY=PUBLIC_KEY
```

Remplacer `chrome` par `edge` ou par l’identifiant de la cible affichée par `flutter devices`.

| Cible | URL FastAPI par défaut |
| --- | --- |
| Navigateur et desktop | `http://localhost:8080` |
| Émulateur Android | `http://10.0.2.2:8080` |
| Appareil physique | Ajouter `--dart-define=BACKEND_URL=http://IP_LOCALE_DU_PC:8080` et régler `BACKEND_HOST=0.0.0.0` pour le réseau de démonstration |

Ajouter l’origine web exacte à `WEB_ORIGINS` si le port ou l’hôte diffère. En hébergement HTTPS, publier aussi l’API via HTTPS. Si un proxy est présent, désactiver sa mise en tampon et sa compression pour `/chat/stream` afin que les fragments restent progressifs.

## Utilisation et confidentialité

Le sélecteur affiche le fournisseur, la description, la disponibilité et le modèle actif. Changer de modèle conserve les messages et les documents. Au redémarrage, la sélection la plus récente est restaurée. **New Conversation** utilise le modèle par défaut s’il existe. À la réouverture d’une conversation, le modèle et le mode enregistrés sont restaurés. Une réponse interrompue peut être conservée dans l’historique et régénérée avec son identifiant de tour.

**Normal Chat** interroge le modèle avec l’historique récent. **Document Chat (RAG)** recherche dans les documents prêts de cette conversation. Les PDF et TXT UTF-8 sont limités à 20 Mio et les PDF à 100 pages. Flutter affiche le travail réellement en cours, les avertissements par page et les échecs. Le bouton **Analyze this page** de l’aperçu permet une analyse visuelle ciblée.

Choisir Gemini pour répondre implique l’envoi de la question, de l’historique pertinent et, en mode RAG, des extraits récupérés. L’indexation visuelle demande un accord distinct et envoie des images des pages sélectionnées. En mode d’indexation locale, l’application extrait le texte et les tableaux lisibles par PyMuPDF. L’inférence Ollama fonctionne sur le serveur local sans Internet. Avec Supabase hébergé, l’authentification et l’historique requièrent toujours une connexion à Supabase. Pour une installation entièrement locale, configurer un Supabase auto-hébergé accessible à Flutter et FastAPI. Pour des documents confidentiels, vérifier les conditions de traitement Google avant tout envoi. [Conditions Gemini](https://aistudio.google.com/docs/terms)

Selon l’offre et la région, Google peut utiliser du contenu soumis aux services non payants pour améliorer ses produits. Les conditions qui s’appliquent au projet Google déterminent le traitement. [Conditions Gemini](https://aistudio.google.com/docs/terms)

FastAPI utilise le jeton Supabase de l’appelant pour les écritures PostgREST. Les sessions sont vérifiées via Supabase Auth, puis la propriété des conversations et documents est vérifiée avant tout accès au disque ou à Chroma. Les fichiers et le cache restent sur le serveur, sous `ollama_backend/private_documents/`. Le backend doit tourner avec **un seul worker** pour les tâches d’indexation. Après un redémarrage, un import interrompu peut être relancé depuis la fiche du document. Les anciens fichiers d’exemple peuvent être réimportés via Flutter. Le nouvel index utilise une collection privée distincte, puisque l’ancien index ne contenait pas les propriétaires des documents.

## Architecture

```mermaid
flowchart LR
    Flutter["Flutter · Material 3"] -->|"Session, profil, historique, préférences"| Supabase["Supabase Auth + Postgres RLS"]
    Flutter -->|"Bearer · JSON / NDJSON / multipart"| API["FastAPI · port 8080"]
    API -->|"Vérification du jeton et persistance"| Supabase
    API -->|"Chat ou embeddings"| Ollama["Ollama · llama3.2 + embeddinggemma"]
    API -->|"Génération ou analyse visuelle avec accord"| Gemini["Google Gemini API"]
    API --> Chroma["ChromaDB · index isolé"]
    API --> Disk["Fichiers et cache privés"]
```

```mermaid
flowchart TD
    Upload["PDF / TXT · authentification et empreinte"] --> Local["PyMuPDF · texte par page et tableaux"]
    Local --> Chunk["Texte 800/150 · tableaux structurés"]
    Local --> Graphics["Détection d’images et de formes vectorielles"]
    Graphics -->|"Accord cloud"| Vision["Rendu des pages · Gemini par lots de 2"]
    Vision --> Validate["JSON validé · vraies pages · cache par utilisateur, empreinte, version et modèle"]
    Validate --> Embed["embeddinggemma · lots de 24"]
    Chunk --> Embed
    Embed --> Index["ChromaDB · utilisateur, conversation, document, page, type et fragment"]
    Question["Question · historique récent si utile"] --> Index
    Index --> Evidence["Extraits vérifiables associés à des identifiants"]
    Evidence --> Generation["Ollama ou Gemini"]
    Generation --> Sources["Flux NDJSON et sources effectivement citées"]
    Sources --> History["Messages et références sauvegardés dans Supabase"]
```

Les tableaux complets restent dans Chroma. L’index vectoriel utilise une représentation bornée pour les grandes structures et la génération reçoit des extraits de taille limitée. La fiche de source permet d’afficher le fragment et la page. Les instructions présentes dans un document sont traitées comme des données. Le backend retire les références inconnues. Si la langue de la réponse diffère clairement de celle de la question, le même modèle peut traduire la réponse. Le flux NDJSON utilise alors l’événement `replace` pour afficher la version corrigée avant l’enregistrement.

## Démonstration académique

1. Inscrire un compte dans Flutter, confirmer l’email si requis et se connecter.
2. Ouvrir le Drawer ou le panneau latéral. Vérifier le profil, les paramètres et l’aide.
3. Créer une conversation et choisir **Ollama – Llama 3.2**. Poser une question générale et observer les fragments. Tester **Stop Generation**, puis régénérer.
4. Choisir **Gemini Flash**, poser une question de suivi et autoriser l’envoi. Vérifier que la réponse tient compte des messages précédents et indique le bon modèle.
5. Ouvrir [Swagger](http://localhost:8080/docs) et utiliser **Authorize** avec le jeton d’accès Supabase de l’utilisateur. Pour obtenir un jeton de démonstration via l’API Auth, utiliser les commandes ci-dessous dans un terminal privé. Coller le jeton dans Swagger et l’effacer après la démo.
6. Dans Swagger, tester `POST /chat` avec `{"message":"How does a REST API work?","provider":"ollama","model":"llama3.2"}`. Tester le même endpoint avec le modèle Gemini disponible et `"cloud_consent":true`. Le JSON contient notamment les mesures serveur `first_fragment_ms` et `total_ms`.
7. Dans Flutter, sélectionner le trombone et importer **la brochure officielle EMSI**. Choisir **Allow Gemini analysis**. Attendre **Ready** et examiner les avertissements éventuels.
8. Poser chacune des trois questions ci-dessous. Ouvrir les sources et confronter les extraits à leurs pages. Si une réponse visuelle est incomplète, quand la page est connue ouvrir son aperçu et sélectionner **Analyze this page**, puis régénérer.
9. Changer de modèle dans la même conversation documentaire. Comparer les réponses et les références sur le même index, sans réimport. Utiliser **Chat History** pour renommer, fermer, reprendre et éventuellement supprimer une conversation. Terminer par **Logout**.

```powershell
$project = 'https://PROJECT.supabase.co'
$publishable = 'PUBLIC_KEY'
$credential = Get-Credential -Message 'Compte Supabase de démonstration'
$payload = @{
  email = $credential.UserName
  password = $credential.GetNetworkCredential().Password
} | ConvertTo-Json
$session = Invoke-RestMethod -Method Post -Uri "$project/auth/v1/token?grant_type=password" -Headers @{ apikey = $publishable } -ContentType 'application/json' -Body $payload
Set-Clipboard -Value $session.access_token
Remove-Variable session,payload,credential
```

### Questions EMSI à valider

| Catégorie | Question | Résultat à vérifier |
| --- | --- | --- |
| Texte | En quelle année l’EMSI a-t-elle été créée et dans quelle ville ? | Avril 1986, Casablanca, page 4. |
| Schéma | D’après le schéma des formations, combien de filières principales sont présentées et lesquelles ? | Six, IIR, IAII, GI, GESI, GC et GF. Vérifier la page réelle. |
| Infographie | D’après l’infographie EMSI, combien y a-t-il de campus, de centres de carrières et d’élèves ingénieurs en formation ? | 19 campus, 6 centres de carrières et plus de 16 000 élèves ingénieurs en formation. Vérifier la page réelle. |

Pour mesurer les deux fournisseurs, envoyer les mêmes questions dans la conversation qui contient la brochure. Dans Swagger, obtenir son identifiant dans Supabase et fournir `conversation_id` et `mode: "rag"`. On peut indiquer `document_ids` ou laisser FastAPI sélectionner les documents prêts de cette conversation. Consigner le délai avant le premier fragment, la durée totale, l’exactitude des réponses, les citations et les éventuelles erreurs. Le compte utilisateur doit être propriétaire de la conversation.

## Livrables et validation

Le [rapport de validation](VALIDATION.md) recense les essais, les limites de l’environnement et l’inventaire des fichiers modifiés. Compléter les essais réels de connexion et de persistance sur le projet Supabase après la migration. Ajouter la clé Gemini et fournir la brochure EMSI pour la validation académique complète.

#   A i R a g B o t  
 