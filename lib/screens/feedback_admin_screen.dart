import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../services/supabase_client.dart';
import '../theme/app_theme.dart';

class _AdminFeedbackColors {
  static bool get _dark => AppTheme.isDark;

  static Color get background =>
      _dark ? const Color(0xFF0B0F1A) : const Color(0xFFF8FAFC);
  static Color get card =>
      _dark ? const Color(0xFF111827) : Colors.white;
  static Color get text =>
      _dark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
  static Color get muted =>
      _dark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
  static Color get border =>
      _dark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
  static Color get accent =>
      _dark ? const Color(0xFF818CF8) : const Color(0xFF6366F1);
}

class _AdminFeedbackEntry {
  const _AdminFeedbackEntry({
    required this.id,
    required this.userId,
    required this.title,
    required this.category,
    required this.status,
    required this.createdAt,
    required this.votes,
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
  final String? description;
  final String? adminReply;

  factory _AdminFeedbackEntry.fromMap(Map<String, dynamic> row) {
    final voteRows = row['feedback_votes'];
    var voteCount = 0;
    if (voteRows is List && voteRows.isNotEmpty) {
      final count = (voteRows.first as Map)['count'];
      if (count is num) voteCount = count.toInt();
    }

    return _AdminFeedbackEntry(
      id: row['id'] as String,
      userId: row['user_id'] as String,
      title: row['title'] as String,
      description: row['description'] as String?,
      category: row['category'] as String,
      status: row['status'] as String,
      adminReply: row['admin_reply'] as String?,
      createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
      votes: voteCount,
    );
  }

  _AdminFeedbackEntry copyWith({
    String? status,
    String? adminReply,
    bool clearAdminReply = false,
  }) =>
      _AdminFeedbackEntry(
        id: id,
        userId: userId,
        title: title,
        description: description,
        category: category,
        status: status ?? this.status,
        createdAt: createdAt,
        votes: votes,
        adminReply:
            clearAdminReply ? null : (adminReply ?? this.adminReply),
      );
}

class FeedbackAdminScreen extends StatefulWidget {
  const FeedbackAdminScreen({super.key});

  @override
  State<FeedbackAdminScreen> createState() => _FeedbackAdminScreenState();
}

class _FeedbackAdminScreenState extends State<FeedbackAdminScreen> {
  static const _statuses = <String, String>{
    'todos': 'Todos',
    'aberto': 'Aberto',
    'em_analise': 'Em análise',
    'planejado': 'Planejado',
    'feito': 'Feito',
    'recusado': 'Recusado',
  };
  static const _categories = <String, String>{
    'todos': 'Todas',
    'funcao': 'Funções',
    'bug': 'Bugs',
    'outro': 'Outros',
  };

  List<_AdminFeedbackEntry> _entries = [];
  bool _checkingAccess = true;
  bool _isAdmin = false;
  bool _loading = false;
  String? _loadError;
  String _statusFilter = 'aberto';
  String _categoryFilter = 'todos';
  bool _sortByVotes = false;
  String _search = '';
  final Set<String> _busyEntries = {};

  @override
  void initState() {
    super.initState();
    _checkAccess();
  }

  Future<void> _checkAccess() async {
    try {
      final result = await supabase.rpc('is_admin');
      if (result != true) {
        if (mounted) setState(() => _isAdmin = false);
        return;
      }
      if (mounted) setState(() => _isAdmin = true);
      await _loadEntries();
    } catch (error) {
      if (mounted) {
        setState(() {
          _isAdmin = false;
          _loadError = 'Não foi possível verificar o acesso: $error';
        });
      }
    } finally {
      if (mounted) setState(() => _checkingAccess = false);
    }
  }

  Future<void> _loadEntries() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final rows = await supabase
          .from('feedback')
          .select('*, feedback_votes(count)')
          .order('created_at', ascending: false);
      final entries = rows
          .map((row) => _AdminFeedbackEntry.fromMap(row))
          .toList();
      if (mounted) setState(() => _entries = entries);
    } catch (error) {
      if (mounted) setState(() => _loadError = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<_AdminFeedbackEntry> get _visibleEntries {
    final query = _search.trim().toLowerCase();
    final entries = _entries.where((entry) {
      final statusMatches =
          _statusFilter == 'todos' || entry.status == _statusFilter;
      final categoryMatches =
          _categoryFilter == 'todos' || entry.category == _categoryFilter;
      final textMatches = query.isEmpty ||
          entry.title.toLowerCase().contains(query) ||
          (entry.description?.toLowerCase().contains(query) ?? false);
      return statusMatches && categoryMatches && textMatches;
    }).toList();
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

  void _replaceEntry(_AdminFeedbackEntry updated) {
    setState(() {
      _entries = [
        for (final entry in _entries)
          if (entry.id == updated.id) updated else entry,
      ];
    });
  }

  Future<void> _changeStatus(
    _AdminFeedbackEntry entry,
    String status,
  ) async {
    if (entry.status == status || _busyEntries.contains(entry.id)) return;
    final previous = entry;
    _replaceEntry(entry.copyWith(status: status));
    setState(() => _busyEntries.add(entry.id));
    try {
      await supabase
          .from('feedback')
          .update({'status': status})
          .eq('id', entry.id);
    } catch (error) {
      if (mounted) {
        _replaceEntry(previous);
        _showMessage('Não foi possível atualizar o status: $error');
      }
    } finally {
      if (mounted) setState(() => _busyEntries.remove(entry.id));
    }
  }

  Future<void> _editReply(_AdminFeedbackEntry entry) async {
    if (_busyEntries.contains(entry.id)) return;
    final controller = TextEditingController(text: entry.adminReply ?? '');
    final reply = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Resposta da equipe'),
        content: TextField(
          controller: controller,
          maxLength: 500,
          maxLines: 5,
          decoration: const InputDecoration(
            hintText: 'Escreva uma resposta pública',
            alignLabelWithHint: true,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              dialogContext,
              controller.text.trim(),
            ),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (reply == null) return;

    final previous = entry;
    final updated = entry.copyWith(
      adminReply: reply.isEmpty ? null : reply,
      clearAdminReply: reply.isEmpty,
    );
    _replaceEntry(updated);
    setState(() => _busyEntries.add(entry.id));
    try {
      await supabase
          .from('feedback')
          .update({'admin_reply': reply.isEmpty ? null : reply})
          .eq('id', entry.id);
    } catch (error) {
      if (mounted) {
        _replaceEntry(previous);
        _showMessage('Não foi possível salvar a resposta: $error');
      }
    } finally {
      if (mounted) setState(() => _busyEntries.remove(entry.id));
    }
  }

  Future<void> _deleteEntry(_AdminFeedbackEntry entry) async {
    if (_busyEntries.contains(entry.id)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Excluir feedback?'),
        content: Text('A sugestão "${entry.title}" será removida.'),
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

    final previous = _entries;
    setState(() {
      _busyEntries.add(entry.id);
      _entries = _entries.where((item) => item.id != entry.id).toList();
    });
    try {
      await supabase.from('feedback').delete().eq('id', entry.id);
    } catch (error) {
      if (mounted) {
        setState(() => _entries = previous);
        _showMessage('Não foi possível excluir o feedback: $error');
      }
    } finally {
      if (mounted) setState(() => _busyEntries.remove(entry.id));
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _AdminFeedbackColors.background,
      appBar: AppBar(
        title: const Text('Painel de feedback'),
        backgroundColor: _AdminFeedbackColors.background,
        foregroundColor: _AdminFeedbackColors.text,
        actions: [
          if (_isAdmin)
            IconButton(
              tooltip: 'Atualizar',
              onPressed: _loading ? null : _loadEntries,
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: _checkingAccess
          ? Center(
              child: CircularProgressIndicator(
                  color: _AdminFeedbackColors.accent),
            )
          : !_isAdmin
              ? _buildRestricted()
              : _buildAdminContent(),
    );
  }

  Widget _buildRestricted() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline,
                size: 44, color: _AdminFeedbackColors.muted),
            const SizedBox(height: 12),
            Text(
              'Acesso restrito',
              style: TextStyle(
                color: _AdminFeedbackColors.text,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (_loadError != null) ...[
              const SizedBox(height: 8),
              Text(
                _loadError!,
                textAlign: TextAlign.center,
                style: TextStyle(color: _AdminFeedbackColors.muted),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildAdminContent() {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: Column(
          children: [
            _buildCounters(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                children: [
                  TextField(
                    onChanged: (value) => setState(() => _search = value),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: 'Buscar no título ou descrição',
                      filled: true,
                      fillColor: _AdminFeedbackColors.card,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide:
                            BorderSide(color: _AdminFeedbackColors.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide:
                            BorderSide(color: _AdminFeedbackColors.border),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      DropdownButton<String>(
                        value: _statusFilter,
                        items: _statuses.entries
                            .map((item) => DropdownMenuItem(
                                  value: item.key,
                                  child: Text('Status: ${item.value}'),
                                ))
                            .toList(),
                        onChanged: (value) {
                          if (value != null) {
                            setState(() => _statusFilter = value);
                          }
                        },
                      ),
                      DropdownButton<String>(
                        value: _categoryFilter,
                        items: _categories.entries
                            .map((item) => DropdownMenuItem(
                                  value: item.key,
                                  child: Text('Categoria: ${item.value}'),
                                ))
                            .toList(),
                        onChanged: (value) {
                          if (value != null) {
                            setState(() => _categoryFilter = value);
                          }
                        },
                      ),
                      FilterChip(
                        label: Text(
                            _sortByVotes ? 'Ordenar: votos' : 'Ordenar: data'),
                        selected: _sortByVotes,
                        onSelected: (value) =>
                            setState(() => _sortByVotes = value),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(child: _buildEntryList()),
          ],
        ),
      ),
    );
  }

  Widget _buildCounters() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: _statuses.entries
              .where((item) => item.key != 'todos')
              .map((item) {
            final count =
                _entries.where((entry) => entry.status == item.key).length;
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Chip(
                label: Text('${item.value}: $count'),
                backgroundColor:
                    _statusColor(item.key).withValues(alpha: 0.14),
                side: BorderSide.none,
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildEntryList() {
    if (_loading) {
      return Center(
        child: CircularProgressIndicator(color: _AdminFeedbackColors.accent),
      );
    }
    if (_loadError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Não foi possível carregar o painel.',
                style: TextStyle(color: _AdminFeedbackColors.text),
              ),
              TextButton.icon(
                onPressed: _loadEntries,
                icon: const Icon(Icons.refresh),
                label: const Text('Tentar de novo'),
              ),
            ],
          ),
        ),
      );
    }

    final entries = _visibleEntries;
    if (entries.isEmpty) {
      return Center(
        child: Text(
          'Nenhum feedback corresponde aos filtros.',
          style: TextStyle(color: _AdminFeedbackColors.muted),
          textAlign: TextAlign.center,
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _loadEntries,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        itemCount: entries.length,
        separatorBuilder: (_, __) => const SizedBox(height: 12),
        itemBuilder: (context, index) {
          final entry = entries[index];
          return _AdminFeedbackCard(
            entry: entry,
            busy: _busyEntries.contains(entry.id),
            onStatusChanged: (status) => _changeStatus(entry, status),
            onReply: () => _editReply(entry),
            onDelete: () => _deleteEntry(entry),
          );
        },
      ),
    );
  }
}

class _AdminFeedbackCard extends StatelessWidget {
  const _AdminFeedbackCard({
    required this.entry,
    required this.busy,
    required this.onStatusChanged,
    required this.onReply,
    required this.onDelete,
  });

  final _AdminFeedbackEntry entry;
  final bool busy;
  final ValueChanged<String> onStatusChanged;
  final VoidCallback onReply;
  final VoidCallback onDelete;

  static const _statuses = <String, String>{
    'aberto': 'Aberto',
    'em_analise': 'Em análise',
    'planejado': 'Planejado',
    'feito': 'Feito',
    'recusado': 'Recusado',
  };

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _AdminFeedbackColors.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _AdminFeedbackColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  entry.title,
                  style: TextStyle(
                    color: _AdminFeedbackColors.text,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${entry.votes} votos',
                style: TextStyle(
                  color: _AdminFeedbackColors.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _AdminChip(
                label: _categoryLabel(entry.category),
                color: _AdminFeedbackColors.accent,
              ),
              _AdminChip(
                label: _statusLabel(entry.status),
                color: _statusColor(entry.status),
              ),
            ],
          ),
          if ((entry.description ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              entry.description!,
              style: TextStyle(color: _AdminFeedbackColors.text, height: 1.4),
            ),
          ],
          const SizedBox(height: 10),
          Text(
            'Por ${entry.userId.substring(0, entry.userId.length < 8 ? entry.userId.length : 8)}'
            ' · ${DateFormat('dd/MM/yyyy HH:mm').format(entry.createdAt)}',
            style: TextStyle(color: _AdminFeedbackColors.muted, fontSize: 12),
          ),
          if ((entry.adminReply ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Resposta atual: ${entry.adminReply}',
              style: TextStyle(color: _AdminFeedbackColors.muted),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              DropdownButton<String>(
                value: entry.status,
                items: _statuses.entries
                    .map((item) => DropdownMenuItem(
                          value: item.key,
                          child: Text(item.value),
                        ))
                    .toList(),
                onChanged: busy
                    ? null
                    : (status) {
                        if (status != null) onStatusChanged(status);
                      },
              ),
              OutlinedButton.icon(
                onPressed: busy ? null : onReply,
                icon: const Icon(Icons.reply, size: 18),
                label: Text(
                  (entry.adminReply ?? '').isEmpty
                      ? 'Responder'
                      : 'Editar resposta',
                ),
              ),
              IconButton(
                tooltip: 'Excluir feedback',
                onPressed: busy ? null : onDelete,
                icon: const Icon(Icons.delete_outline),
                color: const Color(0xFFEF4444),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AdminChip extends StatelessWidget {
  const _AdminChip({required this.label, required this.color});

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
