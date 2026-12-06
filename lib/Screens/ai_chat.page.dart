import 'dart:async';
import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../models/chat_models.dart';
import '../services/chat_api.dart';
import '../services/chat_controller.dart';
import '../theme.dart';
import 'workspace_pages.dart';

class ModelPicker extends StatelessWidget {
  const ModelPicker({
    super.key,
    required this.controller,
    required this.enabled,
  });
  final ChatController controller;
  final bool enabled;

  Future<void> _show(BuildContext context) async {
    final choice = await showDialog<AIModel>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Choose a model'),
        content: SizedBox(
          width: 420,
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (controller.loadingModels) const LinearProgressIndicator(),
                  if (controller.modelError case final error?)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(error),
                    ),
                  if (controller.models.isEmpty && !controller.loadingModels)
                    const Text(
                      'No models reported. Check the backend and refresh.',
                    ),
                  for (final model in controller.models)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        model.cloud
                            ? Icons.cloud_outlined
                            : Icons.computer_outlined,
                      ),
                      title: Text(model.name),
                      subtitle: Text(
                        '${model.providerName} · ${model.location}\n${model.description}\n${model.status}',
                      ),
                      trailing: model.key == controller.selected?.key
                          ? const Icon(Icons.check_rounded)
                          : null,
                      enabled: enabled && model.available && !controller.busy,
                      onTap: () => Navigator.pop(context, model),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: controller.loadingModels
                          ? null
                          : controller.refreshModels,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Refresh availability'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    if (choice != null && context.mounted) await controller.select(choice);
  }

  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: enabled ? () => _show(context) : null,
    style: OutlinedButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          controller.selected?.cloud == true
              ? Icons.cloud_outlined
              : Icons.tune_rounded,
          size: 17,
        ),
        const SizedBox(width: 6),
        ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width < 460 ? 106 : 210,
          ),
          child: Text(
            controller.selectedLabel,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
      ],
    ),
  );
}

class AIChatPage extends StatefulWidget {
  const AIChatPage({super.key, required this.controller});
  final ChatController controller;

  @override
  State<AIChatPage> createState() => _AIChatPageState();
}

class _AIChatPageState extends State<AIChatPage> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  bool _confirming = false;
  String? _lastConversation;
  String? _lastTurn;
  String? _lastContent;
  ChatController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    controller.addListener(_chatChanged);
  }

  void _chatChanged() {
    final current = controller.conversationId;
    final last = controller.messages.lastOrNull;
    final changedConversation =
        current != _lastConversation && _lastConversation != null;
    final changedTurn = last?.turn != _lastTurn;
    final changedText = last?.content != _lastContent;
    _lastConversation = current;
    _lastTurn = last?.turn;
    _lastContent = last?.content;
    if (changedConversation) _input.clear();
    if (changedTurn ||
        changedText &&
            (!_scroll.hasClients || _scroll.position.extentAfter < 240)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    }
  }

  @override
  void dispose() {
    controller.removeListener(_chatChanged);
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send({Message? retry}) async {
    if (_confirming ||
        controller.busy ||
        controller.initializing ||
        controller.loading ||
        controller.uploading != null) {
      return;
    }
    final content = retry?.content ?? _input.text.trim();
    if (content.isEmpty) return;
    if (content.length > 6000) {
      showNotice(context, 'Keep messages to 6,000 characters or fewer.');
      return;
    }
    final model = controller.selected;
    if (model == null || !model.available) {
      showNotice(context, 'Choose an available model before sending.');
      return;
    }
    if (controller.mode == 'rag' &&
        !controller.documents.any((doc) => doc.ready)) {
      showNotice(
        context,
        'Import a document and wait for it to be ready, or switch to Normal Chat.',
      );
      return;
    }
    setState(() => _confirming = true);
    var approved = false;
    try {
      if (model.cloud) {
        approved = await confirmAction(
          context,
          'Send to Google Gemini?',
          controller.mode == 'rag'
              ? 'Google will receive this question, recent chat history and relevant excerpts from your indexed documents.'
              : 'Google will receive this message and recent chat history, which may include excerpts from earlier replies.',
          'Send to Gemini',
        );
        if (!approved || !mounted) return;
      }
      if (retry == null) _input.clear();
      final pending = controller.send(
        content,
        cloudConsent: approved,
        retry: retry,
      );
      if (mounted) setState(() => _confirming = false);
      await pending;
    } finally {
      if (mounted && _confirming) setState(() => _confirming = false);
    }
  }

  Future<void> _pick() async {
    if (_confirming || controller.busy || controller.uploading != null) return;
    setState(() => _confirming = true);
    try {
      const formats = XTypeGroup(
        label: 'PDF and text files',
        extensions: ['pdf', 'txt'],
        mimeTypes: ['application/pdf', 'text/plain'],
        uniformTypeIdentifiers: ['com.adobe.pdf', 'public.plain-text'],
      );
      final file = await openFile(acceptedTypeGroups: [formats]);
      if (file == null || !mounted) return;
      final size = await file.length();
      if (!mounted) return;
      if (size <= 0 || size > 20 * 1024 * 1024) {
        showNotice(context, 'Choose a nonempty file of 20 MB or less.');
        return;
      }
      bool? cloud = false;
      if (file.name.toLowerCase().endsWith('.pdf')) {
        cloud = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(
              file.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            content: Text(
              '${Document.formatSize(size)}\n\n'
              'Local indexing extracts readable text and supported tables. Gemini visual analysis sends '
              'selected rendered pages to Google to read diagrams, scanned tables and infographics.'
              '${controller.visionAvailable ? '' : '\n\nGemini visual analysis is currently unavailable.'}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              OutlinedButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Index locally'),
              ),
              FilledButton(
                onPressed: controller.visionAvailable
                    ? () => Navigator.pop(context, true)
                    : null,
                child: const Text('Allow Gemini analysis'),
              ),
            ],
          ),
        );
      }
      if (cloud != null && mounted) {
        final task = controller.upload(file, size, cloud);
        setState(() => _confirming = false);
        await task;
      }
    } catch (error) {
      if (mounted) showNotice(context, requestError(error));
    } finally {
      if (mounted && _confirming) setState(() => _confirming = false);
    }
  }

  void _suggest(String text) {
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _focus.requestFocus();
  }

  Future<void> _openSource(DocumentSource source) async {
    final document = controller.documents
        .where((doc) => doc.id == source.documentId)
        .firstOrNull;
    await _showDocumentPage(
      context,
      controller,
      source.documentId,
      source.filename,
      source.page,
      source: source,
      document: document,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final ready =
          !controller.loading &&
          !controller.initializing &&
          !_confirming &&
          controller.uploading == null;
      final theme = Theme.of(context);
      return Column(
        children: [
          if (controller.loading || controller.initializing)
            const LinearProgressIndicator(minHeight: 2),
          _width(
            Padding(
              padding: const EdgeInsets.only(top: 9, bottom: 3),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ChoiceChip(
                      label: const Text('Normal Chat'),
                      avatar: const Icon(Icons.chat_bubble_outline, size: 15),
                      selected: controller.mode == 'chat',
                      onSelected: ready && !controller.busy
                          ? (_) => controller.changeMode('chat')
                          : null,
                    ),
                    ChoiceChip(
                      label: const Text('Document Chat (RAG)'),
                      avatar: const Icon(Icons.description_outlined, size: 15),
                      selected: controller.mode == 'rag',
                      onSelected: ready && !controller.busy
                          ? (_) => controller.changeMode('rag')
                          : null,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (controller.documents.isNotEmpty ||
              controller.uploading != null ||
              controller.documentError != null)
            _width(
              _DocumentTray(
                controller: controller,
                locked: !ready || controller.busy,
              ),
            ),
          if (controller.error case final error?)
            _width(_Feedback(text: error, onClose: controller.clearError)),
          if (controller.modelError case final error?)
            _width(_Feedback(text: error, onClose: null)),
          Expanded(
            child: controller.messages.isEmpty
                ? LayoutBuilder(
                    builder: (context, bounds) => SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: (bounds.maxHeight - 28).clamp(
                            0,
                            double.infinity,
                          ),
                        ),
                        child: Center(
                          child: _width(
                            _Welcome(
                              documentMode: controller.mode == 'rag',
                              onSuggestion: _suggest,
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    itemCount: controller.messages.length,
                    itemBuilder: (context, index) {
                      final message = controller.messages[index];
                      final question = index > 0
                          ? controller.messages[index - 1]
                          : null;
                      return _width(
                        Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: _Bubble(
                            message: message,
                            onSource: _openSource,
                            onRetry:
                                !message.user &&
                                    !controller.busy &&
                                    ready &&
                                    question?.turn == message.turn &&
                                    controller.selected?.available == true
                                ? () => _send(retry: question)
                                : null,
                          ),
                        ),
                      );
                    },
                  ),
          ),
          _width(
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 14),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(5, 5, 6, 5),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      IconButton(
                        tooltip: 'Import document',
                        onPressed: ready && !controller.busy ? _pick : null,
                        icon: const Icon(Icons.attach_file_rounded),
                      ),
                      Expanded(
                        child: TextField(
                          controller: _input,
                          focusNode: _focus,
                          minLines: 1,
                          maxLines: 6,
                          maxLength: 6000,
                          keyboardType: TextInputType.multiline,
                          textInputAction: TextInputAction.newline,
                          decoration: InputDecoration(
                            counterText: '',
                            hintText: controller.mode == 'rag'
                                ? 'Ask about your documents'
                                : 'Message the assistant',
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 13,
                              horizontal: 5,
                            ),
                          ),
                        ),
                      ),
                      if (controller.busy)
                        IconButton.filledTonal(
                          tooltip: 'Stop Generation',
                          onPressed: controller.stopping
                              ? null
                              : controller.stop,
                          icon: const Icon(Icons.stop_rounded),
                        )
                      else
                        ValueListenableBuilder(
                          valueListenable: _input,
                          builder: (context, value, _) => IconButton.filled(
                            tooltip: 'Send message',
                            onPressed:
                                ready &&
                                    value.text.trim().isNotEmpty &&
                                    controller.selected?.available == true
                                ? _send
                                : null,
                            icon: const Icon(Icons.arrow_upward_rounded),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );

  Widget _width(Widget child) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 850),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: SizedBox(width: double.infinity, child: child),
      ),
    ),
  );
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.documentMode, required this.onSuggestion});
  final bool documentMode;
  final ValueChanged<String> onSuggestion;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final suggestions = documentMode
        ? const [
            (
              'Summarize the document',
              'Summarize the document and cite the pages you use.',
            ),
            (
              'Explain the visuals',
              'What do the diagrams or infographics show? Cite the relevant pages.',
            ),
            (
              'Find the key figures',
              'Which figures and units are important in this document? Cite your sources.',
            ),
          ]
        : const [
            (
              'Explain a concept',
              'Explain how retrieval-augmented generation works using a simple example.',
            ),
            (
              'Plan a project',
              'Help me outline a Flutter project for a one-week assignment.',
            ),
            (
              'Practice an interview',
              'Ask me one technical interview question about REST APIs.',
            ),
          ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const AssistantMark(size: 60),
        const SizedBox(height: 20),
        Text(
          documentMode ? 'Explore your documents' : 'How can I help?',
          style: text.headlineLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 10),
        Text(
          documentMode
              ? 'Ask a question and follow the answer back to its sources.'
              : 'Ask a question or attach a document to explore it.',
          style: text.bodyLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (label, prompt) in suggestions)
              ActionChip(
                label: Text(label),
                onPressed: () => onSuggestion(prompt),
              ),
          ],
        ),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message, required this.onSource, this.onRetry});
  final Message message;
  final ValueChanged<DocumentSource> onSource;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (message.user) {
      return LayoutBuilder(
        builder: (context, bounds) => Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: bounds.maxWidth * .85),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.secondaryContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 15,
                  vertical: 11,
                ),
                child: SelectableText(
                  message.content,
                  style: TextStyle(
                    color: colors.onSecondaryContainer,
                    height: 1.45,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 4),
          child: AssistantMark(size: 29),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (message.content.isNotEmpty)
                    _Markdown(text: message.content),
                  if (message.status == 'generating')
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        children: [
                          SizedBox.square(
                            dimension: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          SizedBox(width: 8),
                          Text('Generating…'),
                        ],
                      ),
                    ),
                  if (message.status == 'interrupted' ||
                      message.status == 'failed')
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        message.status == 'interrupted'
                            ? 'Generation interrupted'
                            : 'Generation failed',
                        style: TextStyle(color: colors.error),
                      ),
                    ),
                  if (message.sources.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text('Cited sources', style: theme.textTheme.labelLarge),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final source in message.sources)
                          ActionChip(
                            avatar: const Icon(
                              Icons.article_outlined,
                              size: 16,
                            ),
                            label: Text(
                              source.label,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onPressed: () => onSource(source),
                          ),
                      ],
                    ),
                  ],
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Text(
                          '${message.provider == 'gemini' ? 'Google Gemini' : 'Ollama'} · ${message.model ?? ''}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (message.content.isNotEmpty)
                        IconButton(
                          tooltip: 'Copy response',
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: message.content),
                            );
                            if (context.mounted) {
                              showNotice(context, 'Response copied.');
                            }
                          },
                          icon: const Icon(
                            Icons.content_copy_rounded,
                            size: 17,
                          ),
                        ),
                      if (onRetry != null)
                        IconButton(
                          tooltip: 'Regenerate response',
                          onPressed: onRetry,
                          icon: const Icon(Icons.refresh_rounded, size: 20),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Markdown extends StatelessWidget {
  const _Markdown({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) =>
      // ignore: deprecated_member_use
      MaterialUiCompatibilityBridge(
        child: MarkdownBody(
          data: text,
          selectable: true,
          imageBuilder: (_, _, alt) => Text(alt ?? 'Image reference'),
        ),
      );
}

class _Feedback extends StatelessWidget {
  const _Feedback({required this.text, required this.onClose});
  final String text;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: ListTile(
          dense: true,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          tileColor: colors.errorContainer,
          textColor: colors.onErrorContainer,
          title: Text(text),
          leading: Icon(Icons.info_outline, color: colors.onErrorContainer),
          trailing: onClose == null
              ? null
              : IconButton(
                  tooltip: 'Dismiss',
                  onPressed: onClose,
                  icon: const Icon(Icons.close),
                ),
        ),
      ),
    );
  }
}

class _DocumentTray extends StatelessWidget {
  const _DocumentTray({required this.controller, required this.locked});
  final ChatController controller;
  final bool locked;

  Future<void> _actions(BuildContext context, Document document) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(document.name),
        content: SizedBox(
          width: 390,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${document.statusLabel} · ${Document.formatSize(document.size)}',
                ),
                if (document.error case final message?) Text(message),
                for (final warning in document.warnings)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(warning),
                  ),
                if (document.type == 'pdf')
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      document.multimodal
                          ? 'Gemini visual analysis selected'
                          : 'Local text and table indexing',
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          if (!document.processing) ...[
            TextButton(
              onPressed: () => Navigator.pop(context, 'preview'),
              child: const Text('Preview'),
            ),
            if (!locked)
              TextButton(
                onPressed: () => Navigator.pop(context, 'remove'),
                child: const Text('Remove'),
              ),
            if (!locked && document.status == 'failed')
              FilledButton(
                onPressed: () => Navigator.pop(context, 'retry'),
                child: const Text('Retry indexing'),
              ),
            if (!locked &&
                document.type == 'pdf' &&
                document.ready &&
                controller.visionAvailable &&
                (document.status == 'ready_partial' || !document.multimodal))
              FilledButton(
                onPressed: () => Navigator.pop(context, 'analyze'),
                child: const Text('Analyze with Gemini'),
              ),
          ],
        ],
      ),
    );
    if (!context.mounted) return;
    switch (choice) {
      case 'preview':
        await _showDocumentPage(
          context,
          controller,
          document.id,
          document.name,
          1,
          document: document,
        );
      case 'remove':
        if (await confirmAction(
          context,
          'Remove document?',
          'Remove this file and its index from the conversation.',
          'Remove',
        )) {
          await controller.remove(document);
        }
      case 'retry' || 'analyze':
        final cloud = choice == 'analyze' || document.multimodal;
        if (!cloud ||
            await confirmAction(
              context,
              'Allow Gemini visual analysis?',
              'Selected pages will be sent to Google for analysis.',
              'Allow analysis',
            )) {
          await controller.analyze(document, cloud);
        }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (controller.documentError case final error?)
        Row(
          children: [
            Expanded(child: _Feedback(text: error, onClose: null)),
            IconButton(
              tooltip: 'Retry loading documents',
              onPressed: controller.refreshDocuments,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
      if (controller.uploading case final name?)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Uploading $name · ${Document.formatSize(controller.uploadSize)}',
              ),
              const SizedBox(height: 4),
              const LinearProgressIndicator(minHeight: 2),
            ],
          ),
        ),
      if (controller.documents.isNotEmpty)
        SizedBox(
          height: 55,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: controller.documents.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (context, index) {
              final document = controller.documents[index];
              return Center(
                child: ActionChip(
                  avatar: document.processing
                      ? const SizedBox.square(
                          dimension: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          document.status == 'ready'
                              ? Icons.check_circle_outline
                              : Icons.info_outline,
                          size: 17,
                        ),
                  label: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 280),
                    child: Text(
                      '${document.name} · ${document.statusLabel}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  onPressed: () => _actions(context, document),
                ),
              );
            },
          ),
        ),
    ],
  );
}

Future<void> _showDocumentPage(
  BuildContext context,
  ChatController controller,
  String id,
  String name,
  int initialPage, {
  DocumentSource? source,
  Document? document,
}) async {
  var current = initialPage;
  var request = controller.api.page(id, current);
  var shouldAnalyze = false;
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        void go(int page) => setState(() {
          current = page;
          request = controller.api.page(id, page);
        });
        return AlertDialog(
          title: Text(
            '$name · Page $current',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          content: SizedBox(
            width: 630,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (source != null) ...[
                    Text(
                      source.label,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    if (source.analysisModel.isNotEmpty)
                      Text('Visual analysis: ${source.analysisModel}'),
                    const SizedBox(height: 8),
                    _Markdown(text: source.excerpt),
                    const Divider(),
                  ],
                  FutureBuilder<Uint8List>(
                    future: request,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const LinearProgressIndicator();
                      }
                      if (!snapshot.hasData) {
                        return Text(
                          requestError(
                            snapshot.error ??
                                const ApiException('Preview unavailable.'),
                          ),
                        );
                      }
                      final data = snapshot.data!;
                      final image =
                          data.length >= 3 &&
                          data[0] == 255 &&
                          data[1] == 216 &&
                          data[2] == 255;
                      if (!image) {
                        return SelectableText(
                          utf8.decode(data, allowMalformed: true),
                        );
                      }
                      return Image.memory(
                        data,
                        fit: BoxFit.contain,
                        semanticLabel: 'Source page $current',
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            if (document != null && document.pageCount > 1) ...[
              IconButton(
                tooltip: 'Previous page',
                onPressed: current > 1 ? () => go(current - 1) : null,
                icon: const Icon(Icons.chevron_left),
              ),
              IconButton(
                tooltip: 'Next page',
                onPressed: current < document.pageCount
                    ? () => go(current + 1)
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
            if (document?.type == 'pdf' &&
                document?.ready == true &&
                controller.visionAvailable &&
                !controller.busy)
              TextButton(
                onPressed: () {
                  shouldAnalyze = true;
                  Navigator.pop(context);
                },
                child: const Text('Analyze this page'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        );
      },
    ),
  );
  if (shouldAnalyze &&
      document != null &&
      context.mounted &&
      await confirmAction(
        context,
        'Analyze page $current with Gemini?',
        'This rendered page will be sent to Google and its analysis added to the document index.',
        'Allow analysis',
      )) {
    await controller.analyze(document, true, page: current);
  }
}
