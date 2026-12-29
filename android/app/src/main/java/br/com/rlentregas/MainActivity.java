package br.com.rlentregas;

import android.Manifest;
import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.view.View;
import android.util.Base64;
import android.webkit.CookieManager;
import android.webkit.GeolocationPermissions;
import android.webkit.JavascriptInterface;
import android.webkit.PermissionRequest;
import android.webkit.ValueCallback;
import android.provider.MediaStore;
import java.io.File;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Toast;

/**
 * Central RL — app Android.
 * Abre o sistema online da Central numa tela própria. Como o conteúdo vem da internet,
 * toda melhoria publicada no site chega no app sem precisar instalar um APK novo.
 */
public class MainActivity extends Activity {
    private volatile boolean segurarApp = false;

    /** Endereço fixo de entrada. A página /central/ decide para onde ir (teste ou oficial).
     *  CORRIGIDO em 14/12: soltoupegou.com.br não está quebrado nem tomado por outro projeto —
     *  é o próprio repositório "soltoupegou" (proxy fino, busca o conteúdo daqui e mostra com
     *  esse domínio na barra). Mas dentro do app Android a barra de endereço nem aparece, então
     *  passar pelo proxy não traz nenhum benefício pro usuário — só uma etapa de rede a mais que
     *  pode falhar. Por isso o app continua abrindo direto pelo endereço "cru" do GitHub Pages. */
    private static final String INICIO = "https://darioluizrl.github.io/rlmotoboy/central/";
    private static final String[] HOSTS_INTERNOS = {
        "darioluizrl.github.io", "rlentregas.com.br", "www.rlentregas.com.br", "soltoupegou.com.br", "www.soltoupegou.com.br"
    };
    private static final int REQ_LOCAL = 10;
    private static final int REQ_ARQUIVO = 11;
    private static final int REQ_AVISOS = 12;
    private static final int REQ_VOZ = 13;
    private static final int REQ_MIC = 14;
    private static final int REQ_SALVAR = 15;
    /** Arquivo esperando o Android 9 ou anterior escolher onde salvar (lá não dá para salvar direto em Downloads sem permissão). */
    private volatile byte[] salvarDados;
    private PermissionRequest micReq = null;

    /** Comprovante compartilhado pelo app do banco: fica na memória até a página (logada) pegar e anexar ao serviço. */
    private static final int MAX_COMPROVANTE = 8 * 1024 * 1024;
    private volatile byte[] compDados;
    private volatile String compMime;

    private WebView web;
    private ValueCallback<Uri[]> arquivoCallback;
    private Uri fotoUri;
    private GeolocationPermissions.Callback geoCallback;
    private String geoOrigem;

    @Override
    protected void onCreate(Bundle salvo) {
        super.onCreate(salvo);
        web = new WebView(this);
        setContentView(web);

        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);          // mantém o login (Supabase guarda a sessão aqui)
        s.setDatabaseEnabled(true);
        s.setGeolocationEnabled(true);
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(true);
        s.setMediaPlaybackRequiresUserGesture(true);
        s.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        s.setUserAgentString(s.getUserAgentString() + " CentralRL-App/1");
        s.setUserAgentString(s.getUserAgentString() + " SPNativo/2");
        web.addJavascriptInterface(new Ponte(), "SPNativo");
        CookieManager.getInstance().setAcceptCookie(true);
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, true);

        web.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest req) {
                return abrirFora(req.getUrl());
            }
            @Override
            public void onPageStarted(WebView v, String url, Bitmap icon) { urlAtual = url; super.onPageStarted(v, url, icon); }
            @Override
            public void onPageFinished(WebView v, String url) { urlAtual = url; super.onPageFinished(v, url); }
        });

        web.setWebChromeClient(new WebChromeClient() {
            // localização: pede a permissão do Android e libera para a página
            @Override
            public void onGeolocationPermissionsShowPrompt(String origem, GeolocationPermissions.Callback cb) {
                if (!hostInterno(Uri.parse(origem))) { cb.invoke(origem, false, false); return; }
                if (temLocalizacao()) { cb.invoke(origem, true, false); return; }
                geoOrigem = origem; geoCallback = cb;
                requestPermissions(new String[]{Manifest.permission.ACCESS_FINE_LOCATION,
                        Manifest.permission.ACCESS_COARSE_LOCATION}, REQ_LOCAL);
            }
            // microfone (gravar áudio no chat de suporte): pede a permissão do Android e libera só para as páginas do app
            @Override
            public void onPermissionRequest(final PermissionRequest r) {
                boolean mic = false;
                for (String x : r.getResources()) if (PermissionRequest.RESOURCE_AUDIO_CAPTURE.equals(x)) mic = true;
                if (!mic || !hostInterno(r.getOrigin())) { r.deny(); return; }
                if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == android.content.pm.PackageManager.PERMISSION_GRANTED) {
                    r.grant(new String[]{PermissionRequest.RESOURCE_AUDIO_CAPTURE}); return;
                }
                micReq = r;
                requestPermissions(new String[]{Manifest.permission.RECORD_AUDIO}, REQ_MIC);
            }
            // envio de documentos e fotos: câmera na hora + galeria/arquivos
            @Override
            public boolean onShowFileChooser(WebView v, ValueCallback<Uri[]> cb, FileChooserParams p) {
                if (arquivoCallback != null) arquivoCallback.onReceiveValue(null);
                arquivoCallback = cb; fotoUri = null;
                try {
                    Intent i = p.createIntent();
                    i.addCategory(Intent.CATEGORY_OPENABLE);
                    Intent escolha = Intent.createChooser(i, "Câmera ou arquivo");
                    boolean imagem = false;
                    for (String t : p.getAcceptTypes()) if (t != null && t.startsWith("image")) imagem = true;
                    if (imagem) {
                        try {
                            File f = new File(FotoProvider.dir(MainActivity.this), "foto-" + System.currentTimeMillis() + ".jpg");
                            fotoUri = Uri.parse("content://" + FotoProvider.AUTH + "/" + f.getName());
                            Intent cam = new Intent(MediaStore.ACTION_IMAGE_CAPTURE);
                            cam.putExtra(MediaStore.EXTRA_OUTPUT, fotoUri);
                            cam.addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION | Intent.FLAG_GRANT_READ_URI_PERMISSION);
                            cam.setClipData(android.content.ClipData.newRawUri("foto", fotoUri));
                            if (cam.resolveActivity(getPackageManager()) != null)
                                escolha.putExtra(Intent.EXTRA_INITIAL_INTENTS, new Intent[]{cam});
                            else fotoUri = null;
                        } catch (Exception e) { fotoUri = null; }
                    }
                    startActivityForResult(escolha, REQ_ARQUIVO);
                } catch (ActivityNotFoundException e) {
                    arquivoCallback = null;
                    Toast.makeText(MainActivity.this, "Nenhum app para escolher arquivos", Toast.LENGTH_LONG).show();
                    return false;
                }
                return true;
            }
        });

        receberCompartilhado(getIntent());
        buscarTokenPush();
        Uri link = getIntent() != null ? getIntent().getData() : null;
        if (salvo != null) web.restoreState(salvo);
        else web.loadUrl(link != null && hostInterno(link) ? link.toString() : INICIO + "?t=" + System.currentTimeMillis());
    }

    /** Ponte com a página: ligar/desligar o "Disponível" em segundo plano. Só aceita chamadas das páginas do Soltou, Pegou. */
    private class Ponte {
        @JavascriptInterface
        public boolean ligar(String url, String chave, String token) {
            if (!paginaInterna()) return false;
            if (url == null || !url.matches("^https://[a-z0-9]+\\.supabase\\.co$") || token == null || !token.matches("^[a-f0-9]{64}$")) return false;
            runOnUiThread(() -> {
                pedirAvisos();
                DispService.ligar(MainActivity.this, url, chave, token);
                web.postDelayed(MainActivity.this::pedirSemRestricaoBateria, 2500);
            });
            return true;
        }
        /** Comprovante compartilhado esperando: devolve "tipo|tamanho" ou vazio. */
        @JavascriptInterface
        public String comprovante() {
            byte[] d = compDados; String m = compMime;
            if (!paginaInterna() || d == null || m == null) return "";
            return m + "|" + d.length;
        }
        @JavascriptInterface
        public String comprovanteB64() {
            byte[] d = compDados;
            if (!paginaInterna() || d == null) return "";
            return Base64.encodeToString(d, Base64.NO_WRAP);
        }
        @JavascriptInterface
        public void comprovanteLimpar() { if (paginaInterna()) { compDados = null; compMime = null; } }
        /** Falar o endereço (como no Google Maps): abre o reconhecimento de voz do Android e devolve o texto para a página. */
        @JavascriptInterface
        public boolean falar() {
            if (!paginaInterna()) return false;
            runOnUiThread(() -> {
                try {
                    Intent v = new Intent(android.speech.RecognizerIntent.ACTION_RECOGNIZE_SPEECH);
                    v.putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE_MODEL, android.speech.RecognizerIntent.LANGUAGE_MODEL_FREE_FORM);
                    v.putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE, "pt-BR");
                    v.putExtra(android.speech.RecognizerIntent.EXTRA_PROMPT, "Fale o endereço (rua, número, bairro, cidade)");
                    v.putExtra(android.speech.RecognizerIntent.EXTRA_MAX_RESULTS, 1);
                    startActivityForResult(v, REQ_VOZ);
                } catch (Exception e) {
                    web.evaluateJavascript("window.spFalou&&window.spFalou('',true)", null);
                }
            });
            return true;
        }
        @JavascriptInterface
        public void desligar() { if (paginaInterna()) DispService.desligar(MainActivity.this); }
        /** Liga o rastreio ao vivo da corrida em andamento em segundo plano (continua com a tela apagada). */
        @JavascriptInterface
        public boolean rastreioLigar(String url, String chave, String moto) {
            if (!paginaInterna()) return false;
            if (url == null || !url.matches("^https://[a-z0-9]+\\.supabase\\.co$") || moto == null || !moto.matches("^[a-f0-9]{32}$")) return false;
            runOnUiThread(() -> {
                pedirAvisos();
                RastreioService.ligar(MainActivity.this, url, chave, moto);
                web.postDelayed(MainActivity.this::pedirSemRestricaoBateria, 2500);
            });
            return true;
        }
        @JavascriptInterface
        public void rastreioDesligar() { if (paginaInterna()) RastreioService.desligar(MainActivity.this); }
        /** Com serviço em andamento a página pede para o botão Voltar só minimizar (não fechar) o app. */
        @JavascriptInterface
        public void segurar(boolean sim) { if (paginaInterna()) segurarApp = sim; }
        @JavascriptInterface
        public boolean ligado() { return DispService.ligado(MainActivity.this); }
        /** A página acabou de buscar a lista de serviços perto (ids em JSON): com o app na frente o nativo não repete
         *  o disp_ping, e não toca de novo, ao minimizar, para os serviços que a pessoa já viu na tela. */
        @JavascriptInterface
        public void paginaServicos(String idsJson) {
            if (!paginaInterna() || idsJson == null || idsJson.length() > 200_000) return;
            try {
                org.json.JSONArray a = new org.json.JSONArray(idsJson);
                java.util.ArrayList<String> l = new java.util.ArrayList<>();
                for (int i = 0; i < a.length() && i < 1000; i++) { String id = a.optString(i, ""); if (id.matches("^[0-9a-f-]{36}$")) l.add(id); }
                DispService.paginaBuscouServicos(l);
            } catch (Exception ignored) {}
        }
        /** A página acabou de buscar os avisos (até o aviso "ult"): com o app na frente o nativo não repete o avisos_ping. */
        @JavascriptInterface
        public void paginaAvisos(String ult) {
            if (!paginaInterna()) return;
            try { DispService.paginaBuscouAvisos(Long.parseLong(ult)); } catch (Exception ignored) {}
        }
        /** Token do aviso de frete novo (Firebase) deste aparelho, ou vazio se o app foi gerado sem Firebase.
         *  A página salva no banco (push_token_salvar) depois do login do motoboy aprovado. */
        @JavascriptInterface
        public String pushToken() {
            if (!paginaInterna()) return "";
            String t = PushService.token(MainActivity.this);
            if (t.isEmpty()) runOnUiThread(MainActivity.this::buscarTokenPush);
            return t;
        }
        /** Pede a permissão de avisos (Android 13+) sem ligar o Disponível, para o aviso de frete novo aparecer. */
        @JavascriptInterface
        public void avisosPermitir() { if (paginaInterna()) runOnUiThread(MainActivity.this::pedirAvisos); }
        /** Versão instalada do app (ex.: "1.0.9"): a página compara com a última publicada e avisa quando há APK novo. */
        @JavascriptInterface
        public String versao() {
            try { return getPackageManager().getPackageInfo(getPackageName(), 0).versionName; } catch (Exception e) { return ""; }
        }
        /** Recibo e outros arquivos gerados na página (o WebView não baixa nem compartilha sozinho).
         *  b64 = conteúdo em base64; só imagem PNG/JPEG ou PDF, até 10 MB. */
        @JavascriptInterface
        public boolean compartilharArquivo(String b64, String mime, String nome, String texto) {
            if (!paginaInterna()) return false;
            final byte[] d = decodificar(b64, mime);
            if (d == null) return false;
            final String n = nomeSeguro(nome, mime);
            try {
                File pasta = ArquivoProvider.dir(MainActivity.this);
                File[] velhos = pasta.listFiles();
                if (velhos != null) for (File v : velhos) if (System.currentTimeMillis() - v.lastModified() > 3600_000L) v.delete();
                java.io.FileOutputStream out = new java.io.FileOutputStream(new File(pasta, n));
                out.write(d); out.close();
            } catch (Exception e) { return false; }
            final String t = texto == null ? "" : (texto.length() > 500 ? texto.substring(0, 500) : texto);
            runOnUiThread(() -> {
                try {
                    Uri u = Uri.parse("content://" + ArquivoProvider.AUTH + "/" + Uri.encode(n));
                    Intent i = new Intent(Intent.ACTION_SEND);
                    i.setType(mime);
                    i.putExtra(Intent.EXTRA_STREAM, u);
                    if (!t.isEmpty()) i.putExtra(Intent.EXTRA_TEXT, t);
                    i.setClipData(android.content.ClipData.newRawUri(n, u));
                    i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                    Intent escolha = Intent.createChooser(i, "Enviar recibo");
                    escolha.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                    startActivity(escolha);
                } catch (Exception e) {
                    Toast.makeText(MainActivity.this, "Não há app para enviar o arquivo", Toast.LENGTH_LONG).show();
                }
            });
            return true;
        }
        /** Salva no celular: imagem em Fotos (pasta "Soltou Pegou"), PDF em Downloads. */
        @JavascriptInterface
        public boolean salvarArquivo(String b64, String mime, String nome) {
            if (!paginaInterna()) return false;
            final byte[] d = decodificar(b64, mime);
            if (d == null) return false;
            final String n = nomeSeguro(nome, mime);
            final boolean img = mime.startsWith("image/");
            if (Build.VERSION.SDK_INT >= 29) {
                try {
                    android.content.ContentResolver cr = getContentResolver();
                    android.content.ContentValues v = new android.content.ContentValues();
                    v.put(MediaStore.MediaColumns.DISPLAY_NAME, n);
                    v.put(MediaStore.MediaColumns.MIME_TYPE, mime);
                    v.put(MediaStore.MediaColumns.RELATIVE_PATH, img ? android.os.Environment.DIRECTORY_PICTURES + "/Soltou Pegou" : android.os.Environment.DIRECTORY_DOWNLOADS);
                    v.put(MediaStore.MediaColumns.IS_PENDING, 1);
                    Uri onde = img ? MediaStore.Images.Media.EXTERNAL_CONTENT_URI : MediaStore.Downloads.EXTERNAL_CONTENT_URI;
                    Uri u = cr.insert(onde, v);
                    if (u == null) return false;
                    java.io.OutputStream out = cr.openOutputStream(u);
                    if (out == null) { cr.delete(u, null, null); return false; }
                    out.write(d); out.close();
                    v.clear(); v.put(MediaStore.MediaColumns.IS_PENDING, 0);
                    cr.update(u, v, null, null);
                    final String msg = img ? "Recibo salvo nas Fotos (pasta Soltou Pegou)" : "Recibo salvo em Downloads";
                    runOnUiThread(() -> Toast.makeText(MainActivity.this, msg, Toast.LENGTH_LONG).show());
                    return true;
                } catch (Exception e) { return false; }
            }
            // Android 9 ou anterior: a pessoa escolhe a pasta (não precisa de permissão de armazenamento)
            salvarDados = d;
            runOnUiThread(() -> {
                try {
                    Intent i = new Intent(Intent.ACTION_CREATE_DOCUMENT);
                    i.addCategory(Intent.CATEGORY_OPENABLE);
                    i.setType(mime);
                    i.putExtra(Intent.EXTRA_TITLE, n);
                    startActivityForResult(i, REQ_SALVAR);
                } catch (Exception e) {
                    salvarDados = null;
                    Toast.makeText(MainActivity.this, "Não consegui salvar o arquivo", Toast.LENGTH_LONG).show();
                }
            });
            return true;
        }
        /** Abre o download do APK novo no navegador do celular (depois é só tocar para instalar por cima).
         *  O parâmetro ?t= evita que o Android/Chrome reaproveite um soltoupegou.apk antigo já baixado
         *  com o mesmo nome (sem isso, "Atualizar" podia instalar a mesma versão de novo). */
        @JavascriptInterface
        public void baixarAtualizacao() {
            if (!paginaInterna()) return;
            runOnUiThread(() -> {
                try { startActivity(new android.content.Intent(android.content.Intent.ACTION_VIEW, Uri.parse("https://darioluizrl.github.io/rlmotoboy/download/soltoupegou.apk?t=" + System.currentTimeMillis()))); } catch (Exception e) { }
            });
        }
    }

    private static final int MAX_ARQUIVO = 10 * 1024 * 1024;
    private static byte[] decodificar(String b64, String mime) {
        if (b64 == null || mime == null || b64.length() > MAX_ARQUIVO * 4 / 3 + 8) return null;
        if (!(mime.equals("image/png") || mime.equals("image/jpeg") || mime.equals("application/pdf"))) return null;
        try { byte[] d = Base64.decode(b64, Base64.DEFAULT); return d.length > 0 && d.length <= MAX_ARQUIVO ? d : null; }
        catch (Exception e) { return null; }
    }
    /** Nome só com letras, números, - _ e ., com a extensão certa para o tipo. */
    private static String nomeSeguro(String nome, String mime) {
        String ext = mime.equals("application/pdf") ? ".pdf" : mime.equals("image/png") ? ".png" : ".jpg";
        String n = nome == null ? "" : nome.replaceAll("[^A-Za-z0-9._-]", "-");
        int p = n.lastIndexOf('.'); if (p > 0) n = n.substring(0, p);
        n = n.replaceAll("^[.-]+", "");
        if (n.isEmpty()) n = "arquivo";
        if (n.length() > 80) n = n.substring(0, 80);
        return n + ext;
    }

    /** "Compartilhar" imagem ou PDF vindo de outro app (comprovante do banco): lê o arquivo e guarda para a página. */
    private boolean receberCompartilhado(Intent i) {
        if (i == null || !Intent.ACTION_SEND.equals(i.getAction())) return false;
        try {
            Uri u = (Uri) i.getParcelableExtra(Intent.EXTRA_STREAM);
            if (u == null) return false;
            String m = i.getType();
            if (m == null || m.equals("*/*")) m = getContentResolver().getType(u);
            if (m == null || !(m.startsWith("image/") || m.equals("application/pdf"))) {
                Toast.makeText(this, "Envie uma foto ou um PDF do comprovante", Toast.LENGTH_LONG).show();
                return false;
            }
            java.io.InputStream in = getContentResolver().openInputStream(u);
            if (in == null) return false;
            java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
            byte[] buf = new byte[16384]; int n;
            while ((n = in.read(buf)) > 0) {
                out.write(buf, 0, n);
                if (out.size() > MAX_COMPROVANTE) { in.close(); Toast.makeText(this, "Arquivo maior que 8 MB", Toast.LENGTH_LONG).show(); return false; }
            }
            in.close();
            compDados = out.toByteArray(); compMime = m;
            return true;
        } catch (Exception e) {
            Toast.makeText(this, "Não consegui abrir o comprovante", Toast.LENGTH_LONG).show();
            return false;
        }
    }

    private volatile String urlAtual = "";
    private boolean paginaInterna() { return hostInterno(Uri.parse(urlAtual == null ? "" : urlAtual)); }

    /** Uma vez só: pede para o Android não restringir o app na bateria (sem isso a localização para com a tela apagada). */
    private void pedirSemRestricaoBateria() {
        try {
            android.content.SharedPreferences sp = getSharedPreferences("sp_disp_cfg", MODE_PRIVATE);
            if (sp.getBoolean("bat_pedido", false)) return;
            android.os.PowerManager pm = (android.os.PowerManager) getSystemService(POWER_SERVICE);
            if (pm == null || pm.isIgnoringBatteryOptimizations(getPackageName())) return;
            sp.edit().putBoolean("bat_pedido", true).apply();
            startActivity(new Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:" + getPackageName())));
        } catch (Exception ignored) {}
    }

    /** Aviso de frete novo: pede ao Firebase o token deste aparelho e guarda (a página lê pela ponte).
     *  Sem google-services.json no build o Firebase não existe e nada acontece. */
    private void buscarTokenPush() {
        try {
            if (com.google.firebase.FirebaseApp.getApps(this).isEmpty()) return;
            com.google.firebase.messaging.FirebaseMessaging.getInstance().getToken()
                .addOnSuccessListener(t -> PushService.guardarToken(MainActivity.this, t));
        } catch (Throwable ignored) {}
    }

    /** Android 13+: pede permissão para mostrar os avisos de serviço novo. */
    private void pedirAvisos() {
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED)
            requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, REQ_AVISOS);
    }

    private boolean hostInterno(Uri u) {
        if (u == null || u.getHost() == null || !"https".equals(u.getScheme())) return false;
        for (String h : HOSTS_INTERNOS) if (h.equalsIgnoreCase(u.getHost())) return true;
        return false;
    }

    /** Links da Central ficam no app; Google Maps, WhatsApp, telefone etc. abrem no app certo do celular. */
    private boolean abrirFora(Uri u) {
        if (hostInterno(u)) return false;
        String esq = u.getScheme() == null ? "" : u.getScheme();
        if (esq.equals("https") && u.getHost() != null && u.getHost().endsWith(".supabase.co")) return false;
        try {
            startActivity(new Intent(Intent.ACTION_VIEW, u));
        } catch (ActivityNotFoundException e) {
            Toast.makeText(this, "Não há app para abrir este link", Toast.LENGTH_SHORT).show();
        }
        return true;
    }

    private boolean temLocalizacao() {
        return checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
            || checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED;
    }

    @Override
    public void onRequestPermissionsResult(int req, String[] perms, int[] res) {
        super.onRequestPermissionsResult(req, perms, res);
        if (req == REQ_MIC && micReq != null) {
            if (res.length > 0 && res[0] == android.content.pm.PackageManager.PERMISSION_GRANTED) micReq.grant(new String[]{PermissionRequest.RESOURCE_AUDIO_CAPTURE});
            else micReq.deny();
            micReq = null;
        }
        if (req == REQ_LOCAL && geoCallback != null) {
            geoCallback.invoke(geoOrigem, temLocalizacao(), false);
            geoCallback = null; geoOrigem = null;
        }
    }

    @Override
    protected void onActivityResult(int req, int res, Intent dados) {
        super.onActivityResult(req, res, dados);
        if (req == REQ_VOZ) {
            String t = "";
            if (res == RESULT_OK && dados != null) {
                java.util.ArrayList<String> l = dados.getStringArrayListExtra(android.speech.RecognizerIntent.EXTRA_RESULTS);
                if (l != null && !l.isEmpty()) t = l.get(0);
            }
            if (paginaInterna()) web.evaluateJavascript("window.spFalou&&window.spFalou(" + org.json.JSONObject.quote(t) + ",false)", null);
            return;
        }
        if (req == REQ_SALVAR) {
            byte[] d = salvarDados; salvarDados = null;
            if (res == RESULT_OK && dados != null && dados.getData() != null && d != null) {
                try {
                    java.io.OutputStream out = getContentResolver().openOutputStream(dados.getData());
                    if (out != null) { out.write(d); out.close(); Toast.makeText(this, "Recibo salvo", Toast.LENGTH_LONG).show(); }
                } catch (Exception e) { Toast.makeText(this, "Não consegui salvar o arquivo", Toast.LENGTH_LONG).show(); }
            }
            return;
        }
        if (req != REQ_ARQUIVO || arquivoCallback == null) return;
        Uri[] r = WebChromeClient.FileChooserParams.parseResult(res, dados);
        // câmera: o app da câmera grava em fotoUri e não devolve dados
        if (r == null && res == RESULT_OK && fotoUri != null) {
            File f = new File(FotoProvider.dir(this), fotoUri.getLastPathSegment());
            if (f.exists() && f.length() > 0) r = new Uri[]{Uri.fromFile(f)};
        }
        fotoUri = null;
        arquivoCallback.onReceiveValue(r);
        arquivoCallback = null;
    }

    @Override
    protected void onNewIntent(Intent i) {
        super.onNewIntent(i);
        if (receberCompartilhado(i) && paginaInterna())
            web.evaluateJavascript("window.spCompNovo&&window.spCompNovo()", null);
        Uri link = i.getData();
        if (link != null && hostInterno(link)) web.loadUrl(link.toString());
    }

    @Override
    public void onBackPressed() {
        if (segurarApp) { moveTaskToBack(true); return; }   // serviço em andamento: não fecha o app
        if (web.canGoBack()) web.goBack(); else super.onBackPressed();
    }

    @Override
    protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        web.saveState(out);
    }

    @Override protected void onPause() { super.onPause(); DispService.appNaFrente = false; DispService.saiuDaFrente(); web.onPause(); CookieManager.getInstance().flush(); }
    @Override protected void onResume() { super.onResume(); DispService.appNaFrente = true; web.onResume(); }
}
