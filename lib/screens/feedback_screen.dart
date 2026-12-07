import 'package:material_ui/material_ui.dart';

import '../services/supabase_client.dart';
import '../theme/app_theme.dart';

class _FeedbackColors {
  static bool get _dark => AppTheme.isDark;

  static Color get background =>
      _dark ? const Color(0xFF0B0F1A) : const Color(0xFFF8FAFC);
  static Color get card => _dark ? const Color(0xFF111827) : Colors.white;
  static Color get text =>
      _dark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
  static Color get muted =>
      _dark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
  static Color get border =>
      _dark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
  static Color get accent =>
      _dark ? const Color(0xFF818CF8) : const Color(0xFF6366F1);
}

class _FeedbackEntry {
  const _FeedbackEntry({
    required this.id,
    required this.userId,
    required this.title,
    required this.category,
    required this.status,
    required this.createdAt,
    required this.votes,
    required this.voted,
    this.description,
    this.adminReply,
  });

  final String id;
  final String userId;
  final String title;
  final String category;
  final String status;
  final DateTime createdAt;
  final int votes;
  final bool voted;
  final String? description;
  final String? adminReply;

  factory _FeedbackEntry.fromMap(
    Map<String, dynamic> row,
    Set<String> myVoteIds,
  ) {
    final voteRows = row['feedback_votes'];
    var voteCount = 0;
    if (voteRows is List && voteRows.isNotEmpty) {
      final count = (voteRows.first as Map)['count'];
      if (count is num) voteCount = count.toInt();
    }

    return _FeedbackEntry(
      id: row['id'] as String,
      userId: row['user_id'] as String,
      title: row['title'] as String,
      description: row['description'] as String?,
      category: row['category'] as String,
      status: row['status'] as String,
      adminReply: row['admin_reply'] as String?,
      createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
      votes: voteCount,
      voted: myVoteIds.contains(row['id']),
    );
  }

  _FeedbackEntry copyWith({int? votes, bool? voted}) => _FeedbackEntry(
        id: id,
        userId: userId,
        title: title,
        description: description,
        category: category,
        status: status,
        createdAt: createdAt,
        votes: votes ?? this.votes,
        voted: voted ?? this.voted,
        adminReply: adminReply,
      );
}

class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({super.key});

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> {
  static const _categories = <String, String>{
    'todos': 'Todas',
    'funcao': 'Funções',
    'bug': 'Bugs',
    'outro': 'Outros',
  };

  List<_FeedbackEntry> _entries = [];
  bool _loading = true;
  String? _error;
  bool _sortByVotes = false;
  String _categoryFilter = 'todos';
  final Set<String> _busyVotes = {};
  final Set<String> _busyDeletes = {};

  @override
  void initState() {
    super.initState();
    _loadFeedback();
  }

  Future<void> _loadFeedback() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final user = supabase.auth.currentUser;
      if (user == null) throw StateError('Entre na sua conta para continuar.');

      final rows = await supabase
          .from('feedback')
          .select('*, feedback_votes(count)')
          .order('created_at', ascending: false);
      final voteRows = await supabase
          .from('feedback_votes')
          .select('feedback_id')
          .eq('user_id', user.id);
      final myVoteIds =
          voteRows.map((row) => row['feedback_id'] as String).toSet();
      final entries =
          rows.map((row) => _FeedbackEntry.fromMap(row, myVoteIds)).toList();

      if (mounted) setState(() => _entries = entries);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<_FeedbackEntry> get _visibleEntries {
    final entries = _entries
        .where((entry) =>
            _categoryFilter == 'todos' || entry.category == _categoryFilter)
        .toList();
    if (_sortByVotes) {
      entries.sort((a, b) {
        final byVotes = b.votes.compareTo(a.votes);
        return byVotes != 0 ? byVotes : b.createdAt.compareTo(a.createdAt);
      });
    } else {
      entries.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    }
    return entries;
  }

  void _replaceEntry(_FeedbackEntry updated) {
    setState(() {
      _entries = [
        for (final entry in _entries)
          if (entry.id == updated.id) updated else entry,
      ];
    });
  }

  Future<void> _toggleVote(_FeedbackEntry entry) async {
    final user = supabase.auth.currentUser;
    if (user == null || _busyVotes.contains(entry.id)) return;
    final previous = entry;
    _replaceEntry(entry.copyWith(
      voted: !entry.voted,
      votes: entry.votes + (entry.voted ? -1 : 1),
    ));
    setState(() => _busyVotes.add(entry.id));

    try {
      if (entry.voted) {
        await supabase
            .from('feedback_votes')
            .delete()
            .eq('feedback_id', entry.id)
            .eq('user_id', user.id);
      } else {
        await supabase.from('feedback_votes').insert({
          'feedback_id': entry.id,
          'user_id': user.id,
        });
      }
    } catch (error) {
      if (mounted) {
        _replaceEntry(previous);
        _showMessage('Não foi possível registrar seu voto: $error');
      }
    } finally {
      if (mounted) setState(() => _busyVotes.remove(entry.id));
    }
  }

  Future<void> _deleteOwnEntry(_FeedbackEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Excluir sugestão?'),
        content: const Text('Esta ação não pode ser desfeita.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final previousEntries = _entries;
    setState(() {
      _busyDeletes.add(entry.id);
      _entries = _entries.where((item) => item.id != entry.id).toList();
    });
    try {
      await supabase.from('feedback').delete().eq('id', entry.id);
    } catch (error) {
      if (mounted) {
        setState(() => _entries = previousEntries);
        _showMessage('Não foi possível excluir a sugestão: $error');
      }
    } finally {
      if (mounted) setState(() => _busyDeletes.remove(entry.id));
    }
  }

  Future<void> _showCreateDialog() async {
    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => _NewFeedbackDialog(
        onSubmit: (category, title, description) async {
          await supabase.from('feedback').insert({
            'title': title,
            'description': description,
            'category': category,
          });
        },
      ),
    );
    if (created == true) await _loadFeedback();
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final userId = supabase.auth.currentUser?.id;
    return Scaffold(
      backgroundColor: _FeedbackColors.background,
      appBar: AppBar(
        title: const Text('Sugestões e feedback'),
        backgroundColor: _FeedbackColors.background,
        foregroundColor: _FeedbackColors.text,
        actions: [
          IconButton(
            tooltip: 'Nova sugestão',
            onPressed: _showCreateDialog,
            icon: const Icon(Icons.add_comment_outlined),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        spacing: 8,
                        children: [
                          ChoiceChip(
                            label: const Text('Recentes'),
                            selected: !_sortByVotes,
                            onSelected: (_) =>
                                setState(() => _sortByVotes = false),
                          ),
                          ChoiceChip(
                            label: const Text('Mais votadas'),
                            selected: _sortByVotes,
                            onSelected: (_) =>
                                setState(() => _sortByVotes = true),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: _categories.entries.map((category) {
                          return Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(category.value),
                              selected: _categoryFilter == category.key,
                              onSelected: (_) => setState(
                                  () => _categoryFilter = category.key),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(child: _buildList(userId)),
            ],
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showCreateDialog,
        icon: const Icon(Icons.add),
        label: const Text('Nova sugestão'),
      ),
    );
  }

  Widget _buildList(String? userId) {
    if (_loading) {
      return Center(
        child: CircularProgressIndicator(color: _FeedbackColors.accent),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Não foi possível carregar as sugestões.',
                style: TextStyle(color: _FeedbackColors.text),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: _loadFeedback,
                icon: const Icon(Icons.refresh),
                label: const Text('Tentar de novo'),
              ),
            ],
          ),
        ),
      );
    }

    final entries = _visibleEntries;
    return RefreshIndicator(
      onRefresh: _loadFeedback,
      child: entries.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                SizedBox(
                  height: 260,
                  child: Center(
                    child: Text(
                      _entries.isEmpty
                          ? 'Ainda não há sugestões. Seja o primeiro!'
                          : 'Nenhuma sugestão nesta categoria.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: _FeedbackColors.muted),
                    ),
                  ),
                ),
              ],
            )
          : ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
              itemCount: entries.length,
              separatorBuilder: (_, __) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final entry = entries[index];
                return _FeedbackCard(
                  entry: entry,
                  canDelete: entry.userId == userId && entry.status == 'aberto',
                  voting: _busyVotes.contains(entry.id),
                  deleting: _busyDeletes.contains(entry.id),
                  onVote: () => _toggleVote(entry),
                  onDelete: () => _deleteOwnEntry(entry),
                );
              },
            ),
    );
  }
}

class _FeedbackCard extends StatefulWidget {
  const _FeedbackCard({
    required this.entry,
    required this.canDelete,
    required this.voting,
    required this.deleting,
    required this.onVote,
    required this.onDelete,
  });

  final _FeedbackEntry entry;
  final bool canDelete;
  final bool voting;
  final bool deleting;
  final VoidCallback onVote;
  final VoidCallback onDelete;

  @override
  State<_FeedbackCard> createState() => _FeedbackCardState();
}

class _FeedbackCardState extends State<_FeedbackCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final description = entry.description?.trim() ?? '';
    final reply = entry.adminReply?.trim() ?? '';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _FeedbackColors.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _FeedbackColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _LabelChip(
                label: _categoryLabel(entry.category),
                color: _FeedbackColors.accent,
              ),
              _LabelChip(
                label: _statusLabel(entry.status),
                color: _statusColor(entry.status),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            entry.title,
            style: TextStyle(
              color: _FeedbackColors.text,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (description.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              description,
              maxLines: _expanded ? null : 3,
              overflow:
                  _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
              style: TextStyle(color: _FeedbackColors.muted, height: 1.4),
            ),
            if (description.length > 150)
              TextButton(
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Text(_expanded ? 'Mostrar menos' : 'Ler mais'),
              ),
          ],
          if (reply.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _FeedbackColors.background,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Resposta da equipe',
                    style: TextStyle(
                      color: _FeedbackColors.text,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(reply, style: TextStyle(color: _FeedbackColors.muted)),
                ],
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              TextButton.icon(
                onPressed: widget.voting ? null : widget.onVote,
                icon: Icon(
                  entry.voted ? Icons.thumb_up : Icons.thumb_up_outlined,
                  size: 18,
                ),
                label: Text('${entry.votes}'),
              ),
              const Spacer(),
              if (widget.canDelete)
                TextButton.icon(
                  onPressed: widget.deleting ? null : widget.onDelete,
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('Excluir'),
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFE11D48),
                  ),
                ),
              Text(
                _formatDate(entry.createdAt),
                style: TextStyle(
                  color: _FeedbackColors.muted,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LabelChip extends StatelessWidget {
  const _LabelChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _NewFeedbackDialog extends StatefulWidget {
  const _NewFeedbackDialog({required this.onSubmit});

  final Future<void> Function(
    String category,
    String title,
    String? description,
  ) onSubmit;

  @override
  State<_NewFeedbackDialog> createState() => _NewFeedbackDialogState();
}

class _NewFeedbackDialogState extends State<_NewFeedbackDialog> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  String _category = 'funcao';
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_sending || !(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final description = _descriptionController.text.trim();
      await widget.onSubmit(
        _category,
        _titleController.text.trim(),
        description.isEmpty ? null : description,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      final raw = error.toString();
      if (mounted) {
        setState(() {
          _error = raw.contains('Limite de 5')
              ? 'Você atingiu o limite de 5 sugestões por dia.'
              : 'Não foi possível enviar a sugestão: $raw';
        });
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Nova sugestão'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: _category,
                decoration: const InputDecoration(labelText: 'Categoria'),
                items: const [
                  DropdownMenuItem(value: 'funcao', child: Text('Função')),
                  DropdownMenuItem(value: 'bug', child: Text('Bug')),
                  DropdownMenuItem(value: 'outro', child: Text('Outro')),
                ],
                onChanged: _sending
                    ? null
                    : (value) {
                        if (value != null) setState(() => _category = value);
                      },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _titleController,
                enabled: !_sending,
                maxLength: 100,
                decoration: const InputDecoration(
                  labelText: 'Título',
                  hintText: 'Resuma sua sugestão',
                ),
                validator: (value) {
                  final length = value?.trim().length ?? 0;
                  if (length < 3 || length > 100) {
                    return 'Use entre 3 e 100 caracteres.';
                  }
                  return null;
                },
              ),
              TextFormField(
                controller: _descriptionController,
                enabled: !_sending,
                maxLength: 1000,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Descrição (opcional)',
                  alignLabelWithHint: true,
                ),
                validator: (value) => (value?.length ?? 0) > 1000
                    ? 'O limite é de 1000 caracteres.'
                    : null,
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: const TextStyle(color: Color(0xFFE11D48)),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _sending ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _sending ? null : _submit,
          child: _sending
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Enviar'),
        ),
      ],
    );
  }
}

String _categoryLabel(String category) => switch (category) {
      'funcao' => 'Função',
      'bug' => 'Bug',
      _ => 'Outro',
    };

String _statusLabel(String status) => switch (status) {
      'em_analise' => 'Em análise',
      'planejado' => 'Planejado',
      'feito' => 'Feito',
      'recusado' => 'Recusado',
      _ => 'Aberto',
    };

Color _statusColor(String status) => switch (status) {
      'em_analise' => const Color(0xFF3B82F6),
      'planejado' => const Color(0xFF8B5CF6),
      'feito' => const Color(0xFF22C55E),
      'recusado' => const Color(0xFFEF4444),
      _ => const Color(0xFF64748B),
    };

String _formatDate(DateTime date) =>
    '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
