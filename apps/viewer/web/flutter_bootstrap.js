{{flutter_js}}
{{flutter_build_config}}

// Everything comes from the viewer command. Without this, Flutter loads fonts
// for other scripts from Google.
_flutter.loader.load({
  config: {
    canvasKitBaseUrl: "canvaskit/",
    fontFallbackBaseUrl: "fallback_fonts/",
  },
});
