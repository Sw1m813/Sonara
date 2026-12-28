part of 'host.dart';

extension _Extensions on _IOSHost {
  _Json _manifest(PluginManifest m, {PluginSource? plugin}) => {
    'id': m.id,
    'name': plugin?.tr(m.info.name) ?? m.info.name,
    'version': m.info.version,
    'author': m.author,
    'detail': plugin?.tr(m.description) ?? m.description,
    'network': m.network,
    'programs': m.process,
    'ipc': m.ipc,
    'player': m.player,
    'ui': m.ui,
    'theme': m.theme,
    'risk': m.securityAudit.level.name,
    'enabled': plugin != null,
    'ops': plugin?.ops.toList() ?? <String>[],
    'policy': app.policyForPlugin(m.id).toJson(),
    'account': app.accounts[m.id]?.name ?? '',
    'signingIn': app.signingIn.contains(m.id),
    'musicKitVerified': plugin?.musicKitVerified ?? false,
    'canUpdate': app.canCheckPluginUpdate(m.id),
    'update': app.pluginUpdates[m.id] ?? '',
    'settings': m.info.settings.isNotEmpty,
  };

  void publishExtensions() {
    final theme = app.themeEngine;
    final ui = theme.activeUiManifest;
    final lyrics = theme.activeLyricsManifest;
    final player = lyrics?.nowPlaying;
    send('appearance', {
      'ui': theme.prefs.activeUiThemeId,
      'lyrics': theme.prefs.activeLyricsThemeId,
      'installed': theme.installedIds,
      'builtins': BuiltinThemes.allBuiltinIds,
      'darkAccent': ui?.darkTokens?.accent ?? ui?.primaryTokens.accent,
      'lightAccent': ui?.lightTokens?.accent ?? ui?.primaryTokens.accent,
      'darkBackground': ui?.darkTokens?.background,
      'lightBackground': ui?.lightTokens?.background,
      'accent': theme.prefs.userAccentColorValue,
      'wallpaper': theme.prefs.backgroundImagePath,
      'lyricWallpaper': theme.prefs.lyricsBackgroundImagePath,
      'blurRadius': activeTheme.backgroundBlur,
      'shade': activeTheme.backgroundDim,
      'glassOpacity': activeTheme.glassOpacity,
      'lyricShade': activeTheme.lyricsBackgroundDim,
      'lyricBlurRadius': activeTheme.lyricsBackgroundBlur,
      'lightImage': activeTheme.lightBackgroundImageBytes == null
          ? 0
          : identityHashCode(activeTheme.lightBackgroundImageBytes),
      'darkImage': activeTheme.darkBackgroundImageBytes == null
          ? 0
          : identityHashCode(activeTheme.darkBackgroundImageBytes),
      'lyricImage': activeTheme.lyricsBackgroundImageBytes == null
          ? 0
          : identityHashCode(activeTheme.lyricsBackgroundImageBytes),
      'backGradient': [
        ...?activeTheme.backgroundGradient?.map((c) => c.toARGB32()),
      ],
      'lightGradient': [
        ...?activeTheme.lightBackgroundGradient?.map((c) => c.toARGB32()),
      ],
      'reducedBlur': theme.prefs.reducedBlurMode,
      'alignment': player?.lyricsAlign.name,
      'size': player?.lyricsFontSize,
      'spacing': player?.lyricsLineHeight,
      'blur': player?.inactiveLyricsBlur,
      'corner': player?.coverRadius,
      'layout': player?.layoutStyle.name,
      'gradient': player?.backgroundGradient,
      'background': player?.backgroundColor,
      'text': player?.textColor,
      'secondary': player?.secondaryTextColor,
      'highlight': player?.accentColor,
      'safe': theme.safeModeTriggered,
    });
    final dialog = app.pluginUi.active;
    final prompt = app.signInPrompt;
    final banner = app.pluginNowPlayingBanner;
    send('plugins', {
      'safe': app.pluginSafeMode,
      'items': [
        for (final s in app.plugins) _manifest(s.manifest, plugin: s),
        for (final m in app.disabledPlugins.values) _manifest(m),
      ],
      'errors': {
        for (final e in app.pluginErrors.entries) p.basename(e.key): e.value,
      },
      'prompt': prompt == null
          ? null
          : {
              'name': prompt.name,
              'qr': prompt.qr,
              'text': prompt.text,
              'source': prompt.source,
            },
      'dialog': dialog == null
          ? null
          : {
              'id': identityHashCode(dialog),
              'plugin': dialog.pluginName,
              'title': dialog.title,
              'message': dialog.message ?? '',
              'confirm': dialog.confirmText,
              'cancel': dialog.cancelText,
              'danger': dialog.danger,
            },
      'cards': [
        for (final item in app.pluginHomeCards)
          {
            'plugin': item.pluginId,
            'title': item.title,
            'subtitle': item.subtitle,
            'action': item.actionId,
          },
      ],
      'menu': [
        for (final item in app.pluginMenuActions)
          {
            'plugin': item.pluginId,
            'title': item.label,
            'subtitle': '',
            'action': item.actionId,
          },
      ],
      'banner': banner == null
          ? null
          : {
              'plugin': banner.pluginId,
              'title': banner.text,
              'subtitle': banner.badge,
              'action': banner.actionId,
            },
    });
    final c = app.connect;
    final pairing = c.activePairPrompt;
    send('connect', {
      'ready': c.initialized,
      'enabled': c.config.enabled,
      'running': c.isServerRunning,
      'name': c.config.deviceName,
      'port': c.listeningPort,
      'uri': c.isServerRunning ? c.buildPairingUri() : null,
      'pin': c.isServerRunning ? c.pairingCode : '',
      'hosts': c.candidateHosts,
      'fingerprint': c.fingerprintShort,
      'device': c.connectedPeerName ?? '',
      'active': c.connectedPeerId ?? '',
      'controlling': c.isControllingRemote,
      'rtt': c.lastRttMs,
      'tier': c.lastHandoffTier,
      'status': c.statusMessage,
      'prompt': pairing?.deviceName,
      'peers': [
        for (final peer in c.sortedPairedDevices)
          {
            'id': peer.deviceId,
            'name': peer.deviceName,
            'online': c.onlineDeviceIds.contains(peer.deviceId),
            'paired': true,
          },
        for (final peer in c.unpairedDiscoveredPeers)
          {
            'id': peer.deviceId,
            'name': peer.deviceName,
            'online': true,
            'paired': false,
          },
      ],
    });
  }

  Future<Object?> extensionCommand(String method, _Json args) async {
    final id = args['id'] as String? ?? '';
    final value = args['value'];
    final theme = app.themeEngine;
    final c = app.connect;
    PairedDeviceRecord peer() =>
        c.pairedDevices.firstWhere((e) => e.deviceId == id);
    PluginSource plugin() => app.plugins.firstWhere((e) => e.id == id);
    switch (method) {
      case 'plugin.directory':
        return [
          for (final item in officialPlugins)
            {
              'id': item.id,
              'name': item.name,
              'url': item.link,
              'detail': item.descOf(L),
            },
        ];
      case 'theme.apply':
        final scope = args['scope'] as String?;
        final ok = await theme.applyThemeById(
          id,
          targetScope: scope == null ? null : ThemeScope.values.byName(scope),
        );
        if (!ok) throw StateError(theme.statusMessage);
      case 'theme.import':
        final bytes = await File(id).readAsBytes();
        if (!await theme.applyPackageBytes(bytes)) {
          throw StateError(theme.statusMessage);
        }
      case 'theme.export':
        final bytes = await theme.buildCurrentThemeBytes(
          name: 'Sonara',
          scope: ThemeScope.values.byName(id),
        );
        final dir = await Directory.systemTemp.createTemp('sonara-theme-');
        final out = File(p.join(dir.path, 'Sonara-$id.ypmtheme'));
        await out.writeAsBytes(bytes);
        return out.path;
      case 'theme.delete':
        if (theme.installedIds.contains(id)) {
          await theme.removeInstalledTheme(id);
        }
      case 'theme.accent':
        if (value is int) {
          await theme.setCustomAccent(value);
        } else {
          await theme.followThemeAccent();
        }
      case 'theme.wallpaper':
        final path = id.isEmpty ? null : id;
        if (path != null &&
            !p.isWithin(
              p.join(
                storage.home,
                'Library',
                'Application Support',
                'SonaraBackgrounds',
              ),
              path,
            )) {
          throw const FileSystemException();
        }
        if (args['lyrics'] == true) {
          await theme.setLyricsBackgroundImage(path);
        } else {
          await theme.setBackgroundImage(path);
        }
      case 'theme.display':
        final prefs = theme.prefs;
        await theme.updatePrefs(
          prefs.copyWith(
            backgroundBlur: (args['blur'] as num?)?.toDouble(),
            backgroundDim: (args['shade'] as num?)?.toDouble(),
            glassOpacityOverride: (args['opacity'] as num?)?.toDouble(),
            reducedBlurMode: args['reducedBlur'] as bool?,
          ),
        );
      case 'plugin.stage':
        if (_staged != null) await _staged!.discard();
        _staged = null;
        final staged = args['local'] == true
            ? await app.fetchPluginZip(id)
            : await app.fetchPluginPackage(id);
        _staged = staged;
        // Preview static translations without executing the uninstalled code.
        final strings = loadPluginLocale(staged.dir, PluginSource.language);
        final info = staged.manifest.info;
        final description = staged.manifest.description;
        return {
          'token': identityHashCode(staged),
          'item': {
            ..._manifest(staged.manifest),
            'name': strings[info.name] ?? info.name,
            'detail': strings[description] ?? description,
          },
          'origin': staged.source,
          'blocked': staged.blocked,
          'conflict': app.pluginIdConflict(staged),
          'ops': staged.ops.toList(),
        };
      case 'plugin.confirm':
        final pkg = _staged;
        if (pkg == null || value != identityHashCode(pkg)) {
          throw StateError(L.sourceNotFound);
        }
        _staged = null;
        try {
          if (pkg.blocked != null) throw StateError(pkg.blocked!);
          await app.installPluginPackage(pkg);
        } finally {
          await pkg.discard();
        }
      case 'plugin.discard':
        if (value == identityHashCode(_staged)) {
          await _staged?.discard();
          _staged = null;
        }
      case 'plugin.safe':
        await app.setPluginSafeMode(value == true);
      case 'plugin.enable':
        await app.setPluginEnabled(id, value == true);
      case 'plugin.uninstall':
        final dir =
            app.plugins.where((e) => e.id == id).firstOrNull?.dir ??
            app.disabledPlugins.entries.firstWhere((e) => e.value.id == id).key;
        await app.uninstallPlugin(id, dir);
      case 'plugin.policy':
        final policy = app.policyForPlugin(id).toJson();
        final key = args['permission'] as String;
        if (policy.containsKey(key) && key != 'allowProcess') {
          policy[key] = value == true;
          policy['allowProcess'] = false;
          await app.setPluginPermissionPolicy(
            id,
            PluginPermissionPolicy.fromJson(policy),
          );
        }
      case 'plugin.settings':
        final s = plugin();
        return [
          for (final field in s.info.settings)
            {
              'key': field.key,
              'type': field.type,
              'title': s.tr(field.label),
              'help': s.tr(field.help),
              'link': field.link,
              'value': s.setting(field.key),
              'options': [
                for (final option in field.options)
                  {'value': option.value, 'label': s.tr(option.label)},
              ],
            },
        ];
      case 'plugin.save':
        await app.setPluginSettings(
          plugin(),
          (value as Map).cast<String, String>(),
        );
      case 'plugin.test':
        return plugin().testConnection((value as Map).cast<String, String>());
      case 'plugin.musicKitService':
        bool editable() =>
            id == MusicKitSource.id &&
            app.plugins.any((s) => s.id == id && s.musicKitVerified) &&
            app.policyForPlugin(id).allowNetwork &&
            !app.signingIn.contains(id) &&
            app.accounts[id] == null;
        if (!editable() || value is! String) return 'unavailable';
        try {
          if (value.isNotEmpty) {
            await MusicKitDeveloperService(value).checkWithApple();
          }
          if (!editable()) return 'unavailable';
          MusicKitSource.configureService(value);
          return 'ok';
        } on DeveloperServiceIssue catch (issue) {
          return issue.name;
        } catch (_) {
          return 'unavailable';
        }
      case 'plugin.signIn':
        var requiresDesktop = false;
        await app.signIn(
          plugin(),
          onDesktopWebSignIn: () => requiresDesktop = true,
        );
        return requiresDesktop;
      case 'plugin.cancel':
        app.cancelSignIn();
      case 'plugin.signOut':
        await app.signOut(plugin());
      case 'plugin.update':
        final version = await app.checkPluginUpdate(id);
        return {
          'version': version ?? '',
          'origin': app.pluginUpdateOrigin(id) ?? '',
        };
      case 'plugin.dialog':
        final active = app.pluginUi.active;
        if (active != null && identityHashCode(active) == args['token']) {
          app.pluginUi.complete(active, value == true);
        }
      case 'plugin.action':
        await app.triggerPluginExtensionAction(id, value as String, {
          if (args['track'] case final String key)
            'track': trackFor(key).ref?.toJson(),
        });
      case 'connect.enable':
        await c.setEnabled(value == true);
      case 'connect.name':
        await c.setDeviceName(id);
      case 'connect.rotate':
        c.rotatePairingCode();
      case 'connect.dismiss':
        c.dismissPairPrompt(reject: value == true);
      case 'connect.scan':
        c.triggerDiscoveryScan();
      case 'connect.reconnect':
        await c.reconnectToPeer(id);
        if (c.connectedPeerId != id) throw StateError(c.statusMessage);
      case 'connect.request':
        final res = await c.requestPairWithDiscovered(
          c.unpairedDiscoveredPeers.firstWhere((e) => e.deviceId == id),
        );
        if (res != null) throw StateError(res);
      case 'connect.pin':
        final res = await c.pairWithDiscoveredPin(
          c.unpairedDiscoveredPeers.firstWhere((e) => e.deviceId == id),
          value as String,
        );
        if (res == null) throw StateError(c.statusMessage);
      case 'connect.pair':
        if (await c.pairWithUri(id) == null) throw StateError(c.statusMessage);
      case 'connect.switch':
        await c.switchOutputToPeer(peer());
      case 'connect.local':
        c.switchOutputToThisDevice();
      case 'connect.disconnect':
        await c.disconnectClient();
      case 'connect.revoke':
        await c.revokeDevice(id);
      case 'connect.handoff':
        await c.handoffToActivePeer(targetPeer: peer());
      case 'connect.pull':
        c.requestRemotePullHandoff();
      case 'connect.check':
        return c.runLoopbackHealthCheck();
      default:
        throw MissingPluginException(method);
    }
    return null;
  }
}
