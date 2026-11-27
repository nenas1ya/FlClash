import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/pages/editor.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'form_page.dart';
import 'form_row.dart';

const customServiceScriptTemplate =
    'function main(res) {\n'
    '  if (res.statusCode >= 200 && res.statusCode < 300) {\n'
    '    return { status: "available" };\n'
    '  }\n'
    '  return { status: "unavailable" };\n'
    '}\n';

sealed class CustomServiceFormResult {
  const CustomServiceFormResult();
}

final class CustomServiceSaved extends CustomServiceFormResult {
  const CustomServiceSaved(this.service);

  final CustomService service;
}

final class CustomServiceDeleted extends CustomServiceFormResult {
  const CustomServiceDeleted(this.id);

  final String id;
}

enum _CustomServiceField { name, url }

class CustomServiceForm extends StatefulWidget {
  const CustomServiceForm({
    super.key,
    this.service,
    this.reservedNames = const {},
  });

  final CustomService? service;
  final Set<String> reservedNames;

  @override
  State<CustomServiceForm> createState() => _CustomServiceFormState();
}

class _CustomServiceFormState extends State<CustomServiceForm> {
  final _urlFocusNode = FocusNode();
  late final TextEditingController _nameController;
  late final TextEditingController _urlController;
  late bool _insecure;
  late String _script;
  bool _attempted = false;

  @override
  void initState() {
    super.initState();
    final service = widget.service;
    _nameController = TextEditingController(text: service?.name ?? '');
    _urlController = TextEditingController(text: service?.url ?? '');
    _insecure = service?.insecure ?? false;
    _script = service?.script ?? '';
  }

  @override
  void dispose() {
    _urlFocusNode.dispose();
    _nameController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  ({_CustomServiceField field, String message})? _issue() {
    final appLocalizations = context.appLocalizations;
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      return (
        field: _CustomServiceField.name,
        message: appLocalizations.emptyTip(appLocalizations.name),
      );
    }
    if (widget.reservedNames.contains(name)) {
      return (
        field: _CustomServiceField.name,
        message: appLocalizations.existsTip(appLocalizations.name),
      );
    }
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      return (
        field: _CustomServiceField.url,
        message: appLocalizations.emptyTip(appLocalizations.url),
      );
    }
    if (!url.isUrl) {
      return (
        field: _CustomServiceField.url,
        message: appLocalizations.urlTip(appLocalizations.url),
      );
    }
    return null;
  }

  void _handleChanged(String _) {
    if (_attempted) {
      setState(() {});
    }
  }

  void _handleSave() {
    if (_issue() != null) {
      setState(() {
        _attempted = true;
      });
      return;
    }
    final service = widget.service;
    final next = CustomService(
      id: service?.id ?? 'custom:${DateTime.now().microsecondsSinceEpoch}',
      name: _nameController.text.trim(),
      url: _urlController.text.trim(),
      insecure: _insecure,
      script: _script.trim().isEmpty ? '' : _script,
    );
    Navigator.of(
      context,
    ).pop<CustomServiceFormResult>(CustomServiceSaved(next));
  }

  Future<void> _handleDelete() async {
    final service = widget.service;
    if (service == null) return;
    final confirmed = await dialogs.showMessage(
      message: TextSpan(text: context.appLocalizations.deleteTip(service.name)),
      destructive: true,
    );
    if (confirmed == true && mounted) {
      Navigator.of(
        context,
      ).pop<CustomServiceFormResult>(CustomServiceDeleted(service.id));
    }
  }

  Future<void> _handleEditScript() async {
    final initial = _script.trim().isEmpty
        ? customServiceScriptTemplate
        : _script;
    void apply(String text) {
      if (!mounted) return;
      setState(() {
        _script = text.trim().isEmpty ? '' : text;
      });
    }

    final page = EditorPage(
      title: context.appLocalizations.serviceScript,
      content: initial,
      readOnly: false,
      language: Language.javaScript,
      onSave: (editorContext, _, content) async {
        apply(await content.readText());
        if (editorContext.mounted) {
          Navigator.of(editorContext).pop();
        }
      },
      onPop: (editorContext, _, content) async {
        final next = await content.readText();
        if (next == initial) {
          return true;
        }
        final res = await dialogs.showSaveChanges();
        if (res == true && editorContext.mounted) {
          apply(next);
          return true;
        }
        return res == false;
      },
    );
    await sheetNavigatorOf(context).push(
      context.isMobileView
          ? CardPageRoute(builder: (_) => page)
          : FadePageRoute(builder: (_) => page),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final issue = _attempted ? _issue() : null;
    final hasScript = _script.trim().isNotEmpty;
    return FormPage(
      title: widget.service == null
          ? appLocalizations.serviceAdd
          : appLocalizations.serviceEdit,
      onSave: _handleSave,
      error: issue?.message,
      actions: [
        if (widget.service != null)
          IconButtonData(
            glyph: AppGlyphs.delete,
            tooltip: appLocalizations.delete,
            onPressed: () => unawaited(_handleDelete()),
          ),
      ],
      children: [
        generateSection(
          items: [
            FormRow(
              title: appLocalizations.name,
              invalid: issue?.field == _CustomServiceField.name,
              trailing: FormRowTextField(
                controller: _nameController,
                autofocus: widget.service == null,
                hintText: appLocalizations.required,
                textInputAction: TextInputAction.next,
                inputFormatters: TextInputLimits.limit(TextInputLimits.name),
                onChanged: _handleChanged,
                onFieldSubmitted: (_) => _urlFocusNode.requestFocus(),
              ),
            ),
            FormRow(
              title: appLocalizations.url,
              invalid: issue?.field == _CustomServiceField.url,
              trailing: FormRowTextField(
                controller: _urlController,
                focusNode: _urlFocusNode,
                hintText: appLocalizations.required,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                autocorrect: false,
                inputFormatters: TextInputLimits.limit(TextInputLimits.url),
                onChanged: _handleChanged,
                onFieldSubmitted: (_) => _handleSave(),
              ),
            ),
            ListItem.toggle(
              title: Text(appLocalizations.serviceIgnoreSsl),
              value: _insecure,
              onChanged: (value) {
                setState(() {
                  _insecure = value;
                });
              },
            ),
          ],
        ),
        generateSection(
          last: true,
          items: [
            ListItem(
              title: Text(appLocalizations.serviceScript),
              subtitle: Text(
                hasScript
                    ? appLocalizations.serviceScriptCustom
                    : appLocalizations.serviceScriptDefault,
              ),
              trailing: const GlyphIcon(AppGlyphs.chevronForward),
              onTap: () => unawaited(_handleEditScript()),
            ),
          ],
        ),
      ],
    );
  }
}
