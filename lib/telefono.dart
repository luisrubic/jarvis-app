import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'api.dart';
import 'dialoghi.dart';
import 'settings.dart';

class ContattoTrovato {
  ContattoTrovato(this.nome, this.numero);
  final String nome;
  final String numero;
}

/// Esegue sul telefono le azioni decise da Jarvis. Quelle con rischio "alto" (chiamare, SMS,
/// toccare, scrivere, leggere lo schermo) mostrano una finestra di conferma: il testo lo scrive
/// il server dai parametri veri, quindi vedi esattamente cosa sta per succedere.
class Telefono {
  Telefono(this.navKey, this.api, this.imp);
  final GlobalKey<NavigatorState> navKey;
  final Api api;
  final Impostazioni imp;

  static const MethodChannel _n = MethodChannel('jarvis/native');
  Timer? _poll;
  bool _inCorso = false;

  /// "casa" e "lavoro" diventano gli indirizzi salvati nelle Impostazioni; il resto resta com'è.
  /// Ritorna null se chiedi casa/lavoro ma l'indirizzo non è stato impostato.
  String? _risolviDestinazione(String richiesta) {
    final r = richiesta.toLowerCase().replaceAll(RegExp(r'[^a-zàèéìòù ]'), ' ').trim();
    const casa = {'casa', 'a casa', 'casa mia', 'a casa mia', 'home', 'il mio indirizzo di casa'};
    const lavoro = {'lavoro', 'al lavoro', 'ufficio', "in ufficio", 'work', 'il mio lavoro'};
    if (casa.contains(r)) return imp.indirizzoCasa.trim().isEmpty ? null : imp.indirizzoCasa.trim();
    if (lavoro.contains(r)) return imp.indirizzoLavoro.trim().isEmpty ? null : imp.indirizzoLavoro.trim();
    return richiesta;
  }

  Future<bool> controlloAttivo() async {
    try {
      return await _n.invokeMethod<bool>('a11yAttivo') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> notificheAttive() async {
    try {
      return await _n.invokeMethod<bool>('notifAttivo') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> apriImpostazioniNotifiche() => _n.invokeMethod('notifImpostazioni');

  Future<void> apriInfoApp() => _n.invokeMethod('infoApp');

  Future<void> apriImpostazioniAccessibilita() => _n.invokeMethod('a11yImpostazioni');

  /// Cerca un nome nella rubrica del telefono (la rubrica non va mai al server). Se i numeri trovati
  /// sono più di uno chiede quale usare. Ritorna null se non c'è nulla o l'utente rinuncia.
  Future<ContattoTrovato?> _risolviContatto(String nome, List<String> esiti) async {
    var permesso = await Permission.contacts.status;
    if (!permesso.isGranted) permesso = await Permission.contacts.request();
    if (!permesso.isGranted) {
      esiti.add('Rubrica non consentita: concedi il permesso a Jarvis nelle Impostazioni di Android.');
      return null;
    }
    List<dynamic> grezzi;
    try {
      grezzi = await _n.invokeMethod<List<dynamic>>('cercaContatti', {'nome': nome}) ?? [];
    } on PlatformException catch (e) {
      esiti.add('Errore rubrica: ${e.message}');
      return null;
    }
    final trovati = grezzi.map((e) {
      final m = Map<String, dynamic>.from(e as Map);
      return ContattoTrovato('${m['nome']}', '${m['numero']}');
    }).toList();
    if (trovati.isEmpty) {
      esiti.add('Non trovo "$nome" in rubrica.');
      return null;
    }
    if (trovati.length == 1) return trovati.first;
    final ctx = navKey.currentContext;
    if (ctx == null || !ctx.mounted) return null;
    final scelto = await showDialog<ContattoTrovato>(
      context: ctx,
      builder: (c) => SimpleDialog(
        title: Text('Quale "$nome"?'),
        children: [
          for (final t in trovati)
            SimpleDialogOption(
              onPressed: () => Navigator.of(c).pop(t),
              child: Text('${t.nome}\n${t.numero}'),
            ),
        ],
      ),
    );
    if (scelto == null) esiti.add('Annullato: nessun contatto scelto.');
    return scelto;
  }

  /// Attiva o spegne il vivavoce durante una chiamata. Prima prova a premere il tasto sullo schermo della
  /// chiamata (serve il controllo del telefono attivo), poi l'impostazione audio, che Android a volte ignora.
  Future<String> _vivavoce(bool acceso) async {
    if (await controlloAttivo()) {
      for (final etichetta in ['Vivavoce', 'Altoparlante', 'Speakerphone', 'Speaker']) {
        try {
          if (await _n.invokeMethod<bool>('a11yTocca', {'testo': etichetta}) ?? false) {
            return 'Vivavoce: premuto "$etichetta"';
          }
        } on PlatformException catch (_) {}
      }
    }
    final ok = await _n.invokeMethod<bool>('speaker', {'on': acceso}) ?? false;
    return ok
        ? 'Vivavoce ${acceso ? 'attivato' : 'spento'} (se non lo senti, premilo tu sullo schermo della chiamata)'
        : 'Non sono riuscito a cambiare il vivavoce: premilo tu sullo schermo della chiamata.';
  }

  /// Ritorna una riga di esito per ogni azione.
  Future<List<String>> esegui(List<Map<String, dynamic>> azioni) async {
    final esiti = <String>[];
    for (var a in azioni) {
      var descrizione = '${a['descrizione']}';
      final argomenti = Map<String, dynamic>.from(a['args'] as Map? ?? {});
      if (argomenti['contatto'] != null && {'chiama', 'sms', 'whatsapp'}.contains('${a['tipo']}')) {
        // il server ha passato un nome: il numero lo cerco io nella rubrica e lo mostro nella conferma
        final c = await _risolviContatto('${argomenti['contatto']}', esiti);
        if (c == null) continue;
        argomenti['numero'] = c.numero;
        final chi = '${c.nome} (${c.numero})';
        final testo = '${argomenti['testo'] ?? ''}';
        final viva = argomenti['vivavoce'] == true ? ' in vivavoce' : '';
        descrizione = switch ('${a['tipo']}') {
          'chiama' => 'CHIAMARE $chi$viva',
          'sms' => 'INVIARE un SMS a $chi: $testo',
          _ => 'Preparare un messaggio WhatsApp a $chi',
        };
        a = {...a, 'args': argomenti, 'descrizione': descrizione};
      }
      if (a['rischio'] == 'alto') {
        final ok = await chiediConferma(navKey.currentContext, 'Jarvis chiede il permesso', descrizione);
        if (!ok) {
          esiti.add('Annullato: $descrizione');
          continue;
        }
      }
      esiti.add(await _una(a));
    }
    return esiti;
  }

  static const _serveAccessibilita = {'globale', 'tocca', 'scrivi', 'scorri', 'leggi'};

  Future<String> _una(Map<String, dynamic> a) async {
    final tipo = '${a['tipo']}';
    final args = Map<String, dynamic>.from(a['args'] as Map? ?? {});
    try {
      if (_serveAccessibilita.contains(tipo) && !await controlloAttivo()) {
        return 'Controllo del telefono non attivo: attivalo in Impostazioni.';
      }
      switch (tipo) {
        case 'apri_app':
          final ok = await _n.invokeMethod<bool>('openApp', {'nome': args['nome']}) ?? false;
          return ok ? 'Aperta l\'app ${args['nome']}' : 'Non trovo l\'app ${args['nome']}';
        case 'sveglia':
          await _n.invokeMethod('alarm', {'ora': args['ora'], 'minuti': args['minuti'], 'etichetta': args['etichetta'] ?? ''});
          return 'Sveglia impostata';
        case 'timer':
          await _n.invokeMethod('timer', {'secondi': args['secondi']});
          return 'Timer avviato';
        case 'whatsapp':
          await _n.invokeMethod('whatsapp', {'numero': args['numero'], 'testo': args['testo']});
          return 'WhatsApp pronto: premi tu invio';
        case 'naviga':
          final dest = _risolviDestinazione('${args['destinazione']}');
          if (dest == null) {
            return 'Indirizzo di casa/lavoro non impostato: scrivilo in Impostazioni > I miei indirizzi';
          }
          await _n.invokeMethod('navigate', {'dest': dest});
          return 'Navigazione aperta';
        case 'torcia':
          await _n.invokeMethod('torch', {'on': args['acceso']});
          return args['acceso'] == true ? 'Torcia accesa' : 'Torcia spenta';
        case 'chiama':
          await _n.invokeMethod('call', {'numero': args['numero'], 'vivavoce': args['vivavoce'] == true});
          if (args['vivavoce'] == true) {
            await Future<void>.delayed(const Duration(seconds: 5));
            return 'Chiamata avviata. ${await _vivavoce(true)}';
          }
          return 'Chiamata avviata';
        case 'vivavoce':
          return _vivavoce(args['acceso'] != false);
        case 'sms':
          await _n.invokeMethod('sendSms', {'numero': args['numero'], 'testo': args['testo']});
          return 'SMS inviato';
        case 'globale':
          final ok = await _n.invokeMethod<bool>('a11yGlobale', {'azione': args['azione']}) ?? false;
          return ok ? 'Fatto: ${args['azione']}' : 'Non riuscito: ${args['azione']}';
        case 'tocca':
          final ok = await _n.invokeMethod<bool>('a11yTocca', {'testo': args['testo']}) ?? false;
          return ok ? 'Toccato "${args['testo']}"' : 'Non trovo "${args['testo']}" sullo schermo';
        case 'scrivi':
          final ok = await _n.invokeMethod<bool>('a11yScrivi', {'testo': args['testo']}) ?? false;
          return ok ? 'Testo scritto' : 'Nessun campo di testo attivo';
        case 'scorri':
          final ok = await _n.invokeMethod<bool>('a11yScorri', {'direzione': args['direzione']}) ?? false;
          return ok ? 'Scorso' : 'Niente da scorrere';
        case 'leggi':
          final t = await _n.invokeMethod<String>('a11yLeggi') ?? '';
          return t.isEmpty ? 'Lo schermo non ha testo leggibile' : 'Sullo schermo:\n$t';
        default:
          return 'Azione sconosciuta: $tipo';
      }
    } on PlatformException catch (e) {
      return 'Errore: ${e.message}';
    }
  }

  // ---- comandi chiesti a Jarvis dal PC: il telefono li ritira ogni 5 secondi (solo app aperta)

  void aggiornaPolling(void Function(List<String>) suEsiti) {
    _poll?.cancel();
    _poll = null;
    if (!imp.riceviDalPc) return;
    _poll = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (_inCorso) return;
      _inCorso = true;
      try {
        final azioni = await api.azioniTelefono();
        if (azioni.isNotEmpty) suEsiti(await esegui(azioni));
      } catch (_) {
        // server spento o rete assente: riprova al prossimo giro
      } finally {
        _inCorso = false;
      }
    });
  }

  void dispose() => _poll?.cancel();
}
