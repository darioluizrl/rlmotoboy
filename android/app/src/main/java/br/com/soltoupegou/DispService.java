package br.com.soltoupegou;

import android.Manifest;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;

import org.json.JSONArray;
import org.json.JSONObject;

import java.text.NumberFormat;
import java.util.HashSet;
import java.util.Locale;
import java.util.Set;

/**
 * Motoboy "Disponível" em segundo plano.
 * Enquanto ele estiver disponível, este serviço (com aviso fixo na barra do celular) continua
 * mandando a localização e procurando serviços perto, mesmo com o app minimizado ou a tela apagada.
 * Usa só um "token de disponibilidade" (não guarda senha nem login). O servidor apaga o token
 * quando ele fica indisponível, e aí o serviço para sozinho.
 */
public class DispService extends Service implements LocationListener {

    static final String PREFS = "sp_disp";
    static final String CANAL_FIXO = "sp_disponivel2";   // canal novo, silencioso (o antigo podia aparecer na tela)
    static final String CANAL_FIXO_VELHO = "sp_disponivel";
    private String ultimoFixo = "";
    static final String CANAL_SERV = "sp_servicos4";      // canal novo: o som só muda em canal novo
    static final String CANAL_MSG = "sp_mensagens1";
    static final String CANAL_SERV_VELHO3 = "sp_servicos3";
    static final String CANAL_SERV_VELHO = "sp_servicos";
    static final String CANAL_SERV_VELHO2 = "sp_servicos2";
    static final int ID_FIXO = 1;
    static final long INTERVALO_MS = 30_000;      // procura serviços a cada 30 s
    static final long TETO_ERRO_MS = 300_000;     // em erro/sem rede: 30 → 60 → 120 → 240 → 300 s (±20%)
    /* A página (WebView) avisa o nativo quando ELA MESMA acabou de buscar a lista (servicos_proximos) ou os avisos
       (avisos_novos). Com o app na frente e a página em dia, o nativo não repete disp_ping/avisos_ping.
       Página antiga (sem esse aviso) = o nativo continua como antes. */
    static final long PAGINA_DISP_VALE_MS = 75_000;     // a página busca a lista a cada 30 s
    static final long PAGINA_AVISOS_VALE_MS = 45_000;   // a página busca avisos a cada 8–20 s
    static volatile boolean appNaFrente = false;   // a tela do app já mostra a lista; não precisa avisar
    static volatile long paginaDispEm = 0, paginaAvisosEm = 0;   // SystemClock.elapsedRealtime() do último aviso da página
    static volatile int paginaQtd = -1;                          // quantos serviços a página está mostrando
    static volatile long paginaAvUlt = -1;                       // último aviso que a página já mostrou
    static final Set<String> paginaVistos = java.util.concurrent.ConcurrentHashMap.newKeySet();
    private static volatile DispService vivo;                    // o serviço rodando (para acordar quando o app sai da frente)

    private LocationManager lm;
    private HandlerThread fio;
    private Handler h;
    private Location ultima;
    private String url, chave, token;
    private final Set<String> vistos = new HashSet<>();
    private final Set<String> meusVistos = new HashSet<>();
    private boolean primeiraBusca = true;
    private long avUlt = -1;                       // último aviso (mensagem etc.) já visto
    private int falhas = 0;                        // erros seguidos (sem rede, servidor ocupado): aumenta a espera
    private long retryAfter = 0;
    private boolean pulouDisp = false;             // algum ciclo deixou a busca com a página (app na frente)
    private boolean escolhidoPorAvisos = false;    // depois disso, o "você foi escolhido" vem pelos avisos
    private android.net.ConnectivityManager.NetworkCallback redeVoltou;
    private PowerManager.WakeLock wl;              // mantém o processador acordado com a tela apagada

    /** Liga (ou atualiza o token) a partir da página do app. */
    static void ligar(Context c, String url, String chave, String token) {
        c.getSharedPreferences(PREFS, MODE_PRIVATE).edit()
            .putString("url", url).putString("chave", chave).putString("token", token).apply();
        Intent i = new Intent(c, DispService.class);
        if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i); else c.startService(i);
    }

    static void desligar(Context c) {
        c.getSharedPreferences(PREFS, MODE_PRIVATE).edit().clear().apply();
        c.stopService(new Intent(c, DispService.class));
    }

    static boolean ligado(Context c) {
        return c.getSharedPreferences(PREFS, MODE_PRIVATE).getString("token", null) != null;
    }

    @Override public IBinder onBind(Intent i) { return null; }

    @Override
    public void onCreate() {
        super.onCreate();
        criarCanais(this);
        fio = new HandlerThread("sp-disp");
        fio.start();
        h = new Handler(fio.getLooper());
        vivo = this;
        ouvirRede();
    }

    /** A página avisa que acabou de buscar a lista de serviços (ids que ela já mostrou). */
    static void paginaBuscouServicos(java.util.Collection<String> ids) {
        paginaVistos.addAll(ids); paginaQtd = ids.size();
        paginaDispEm = android.os.SystemClock.elapsedRealtime();
    }

    /** A página avisa que acabou de buscar os avisos (até qual ela já mostrou). */
    static void paginaBuscouAvisos(long ult) {
        if (ult > paginaAvUlt) paginaAvUlt = ult;
        paginaAvisosEm = android.os.SystemClock.elapsedRealtime();
    }

    /** O app saiu da frente (minimizou, apagou a tela): o nativo volta a buscar já, sem esperar o próximo ciclo. */
    static void saiuDaFrente() {
        DispService s = vivo;
        if (s == null || s.h == null) return;
        s.h.post(() -> { if (s.falhas == 0 && s.token != null && s.url != null) { s.h.removeCallbacksAndMessages(null); s.ciclo(); } });
    }

    /** Internet voltou depois de falhas: tenta em 1–5 s em vez de esperar a espera longa. */
    private void ouvirRede() {
        if (Build.VERSION.SDK_INT < 24) return;
        try {
            android.net.ConnectivityManager cm = (android.net.ConnectivityManager) getSystemService(CONNECTIVITY_SERVICE);
            if (cm == null) return;
            redeVoltou = new android.net.ConnectivityManager.NetworkCallback() {
                @Override public void onAvailable(android.net.Network n) {
                    h.post(() -> { if (falhas > 0 && token != null) { h.removeCallbacksAndMessages(null); h.postDelayed(DispService.this::ciclo, Rede.atrasoVolta()); } });
                }
            };
            cm.registerDefaultNetworkCallback(redeVoltou);
        } catch (Exception ignored) { redeVoltou = null; }
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        SharedPreferences p = getSharedPreferences(PREFS, MODE_PRIVATE);
        url = p.getString("url", null); chave = p.getString("chave", null); token = p.getString("token", null);
        Notification fixa = avisoFixo("Você está disponível", "Recebendo serviços perto de você. Toque para abrir.");
        if (Build.VERSION.SDK_INT >= 29) startForeground(ID_FIXO, fixa, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION);
        else startForeground(ID_FIXO, fixa);
        if (url == null || chave == null || token == null) { pararTudo(); return START_NOT_STICKY; }
        try {
            PowerManager pm = (PowerManager) getSystemService(POWER_SERVICE);
            if (pm != null && (wl == null || !wl.isHeld())) { wl = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "soltoupegou:disp"); wl.setReferenceCounted(false); wl.acquire(); }
        } catch (Exception ignored) {}
        ligarGps();
        h.removeCallbacksAndMessages(null);
        h.post(this::ciclo);
        return START_STICKY;   // se o Android fechar, ele volta sozinho com o mesmo token
    }

    private void ligarGps() {
        try { if (lm != null) lm.removeUpdates(this); } catch (Exception ignored) {}
        lm = (LocationManager) getSystemService(LOCATION_SERVICE);
        if (lm == null) return;
        boolean fina = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED;
        boolean grossa = checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED;
        if (!fina && !grossa) return;
        Looper lp = fio.getLooper();
        try {
            if (fina && lm.isProviderEnabled(LocationManager.GPS_PROVIDER))
                lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, 15_000, 0, this, lp);
        } catch (Exception ignored) {}
        try {
            if (lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER))
                lm.requestLocationUpdates(LocationManager.NETWORK_PROVIDER, 20_000, 0, this, lp);
        } catch (Exception ignored) {}
        try {
            Location a = fina ? lm.getLastKnownLocation(LocationManager.GPS_PROVIDER) : null;
            Location b = lm.getLastKnownLocation(LocationManager.NETWORK_PROVIDER);
            Location c = lm.getLastKnownLocation(LocationManager.PASSIVE_PROVIDER);
            ultima = melhor(melhor(a, b), c);
        } catch (Exception ignored) {}
    }

    private static Location melhor(Location a, Location b) {
        if (a == null) return b; if (b == null) return a;
        return a.getTime() >= b.getTime() - 60_000 ? a : b;
    }

    @Override public void onLocationChanged(Location l) { if (l != null) ultima = l; }
    @Override public void onStatusChanged(String s, int i, Bundle b) {}
    @Override public void onProviderEnabled(String s) {}
    @Override public void onProviderDisabled(String s) {}

    private void ciclo() {
        if (url == null || chave == null || token == null) return;   // ainda não ligou (onStartCommand lê o token)
        boolean erro = false;
        retryAfter = 0;
        long agora = android.os.SystemClock.elapsedRealtime();
        boolean frente = appNaFrente;
        juntarDaPagina();
        boolean pulaDisp = frente && paginaDispEm > 0 && agora - paginaDispEm < PAGINA_DISP_VALE_MS;
        boolean pulaAv = frente && paginaAvisosEm > 0 && agora - paginaAvisosEm < PAGINA_AVISOS_VALE_MS;
        try {
            if (pulaDisp) {
                // a página está na frente e acabou de buscar a lista (e mandou a posição): não repete
                pulouDisp = true;
                int q = paginaQtd;
                if (q >= 0) atualizarFixo("Você está disponível", q == 0 ? "Nenhum serviço perto agora. Avisamos quando aparecer."
                        : q + (q == 1 ? " serviço perto de você" : " serviços perto de você"));
            } else if (ultima == null) {
                atualizarFixo("Você está disponível", "Procurando sua localização… confira se o GPS está ligado.");
            } else {
                JSONObject r = ping(ultima.getLatitude(), ultima.getLongitude());
                if (r == null) {
                    erro = true;
                } else if (!r.optBoolean("ok", false)) {
                    String m = r.optString("motivo");
                    if ("indisponivel".equals(m) || "token".equals(m)) { pararTudo(); return; }
                } else {
                    // primeira busca depois de a página ter cuidado da lista: o "é seu!" já apareceu na página;
                    // o que tiver acontecido no intervalo vem pelos avisos (tipo "escolhido")
                    boolean absorver = pulouDisp;
                    if (absorver) { pulouDisp = false; escolhidoPorAvisos = true; }
                    tratarServicos(r.optJSONArray("servicos"));
                    tratarMeus(r.optJSONArray("meus"), absorver);
                }
            }
        } catch (Exception ignored) {}
        if (!pulaAv) {
            try { if (!ciclarAvisos()) erro = true; } catch (Exception ignored) { erro = true; }
        }
        falhas = erro ? Math.min(falhas + 1, 10) : 0;
        h.removeCallbacksAndMessages(null);
        h.postDelayed(this::ciclo, Rede.espera(INTERVALO_MS, falhas, TETO_ERRO_MS, 0.10, retryAfter));
    }

    /** O que a página já mostrou passa a contar como visto aqui (não toca de novo ao minimizar). */
    private void juntarDaPagina() {
        if (!paginaVistos.isEmpty()) {
            java.util.List<String> l = new java.util.ArrayList<>(paginaVistos);
            paginaVistos.removeAll(l);
            vistos.addAll(l);
            primeiraBusca = false;   // a lista que existia a pessoa já viu na página
        }
        long pu = paginaAvUlt;
        if (pu > avUlt) avUlt = pu;
    }

    /** Mensagens do chat, suporte, interessado novo, pagamento… Não depende de localização: roda a cada ciclo.
     *  Devolve false se não conseguiu falar com o servidor. */
    private boolean ciclarAvisos() throws Exception {
        JSONObject b = new JSONObject();
        b.put("p_token", token); b.put("p_depois", avUlt);
        JSONObject r = chamar("avisos_ping", b);
        if (r == null) return false;
        if (!r.optBoolean("ok", false)) return true;
        long ult = r.optLong("ult", avUlt);
        JSONArray it = r.optJSONArray("itens");
        if (avUlt >= 0 && it != null && !appNaFrente) {
            for (int i = 0; i < it.length(); i++) {
                JSONObject a = it.optJSONObject(i); if (a == null) continue;
                if ("escolhido".equals(a.optString("tipo")) && !escolhidoPorAvisos) continue;   // esse já é avisado por tratarMeus
                boolean msg = "chat".equals(a.optString("tipo")) || "suporte".equals(a.optString("tipo"));
                avisar(3000 + (int) (a.optLong("id") % 100000), a.optString("titulo"), a.optString("texto"), false, msg ? CANAL_MSG : CANAL_SERV);
            }
        }
        escolhidoPorAvisos = false;
        avUlt = Math.max(avUlt, ult);
        return true;
    }

    private JSONObject ping(double lat, double lon) {
        try {
            JSONObject b = new JSONObject();
            b.put("p_token", token); b.put("p_lat", lat); b.put("p_lon", lon);
            return chamar("disp_ping", b);
        } catch (Exception e) { return null; }
    }

    /** null = não conseguiu (sem rede, servidor ocupado ou erro): conta como falha e aumenta a espera. */
    private JSONObject chamar(String rpc, JSONObject b) {
        Rede.Resposta r = Rede.rpc(url, chave, rpc, b.toString());
        if (r.retryAfterMs > retryAfter) retryAfter = r.retryAfterMs;
        if (r.codigo != 200) return null;
        try { return new JSONObject(r.texto); } catch (Exception e) { return null; }
    }

    private void tratarServicos(JSONArray l) {
        if (l == null) return;
        int novos = 0; JSONObject primeiro = null;
        Set<String> agora = new HashSet<>();
        for (int i = 0; i < l.length(); i++) {
            JSONObject s = l.optJSONObject(i); if (s == null) continue;
            String id = s.optString("id"); agora.add(id);
            if (!vistos.contains(id) && !s.optBoolean("eu", false)) { novos++; if (primeiro == null) primeiro = s; }
        }
        vistos.addAll(agora);
        if (vistos.size() > 500) { vistos.clear(); vistos.addAll(agora); }
        atualizarFixo("Você está disponível", l.length() == 0 ? "Nenhum serviço perto agora. Avisamos quando aparecer."
                : l.length() + (l.length() == 1 ? " serviço perto de você" : " serviços perto de você"));
        if (primeiraBusca) { primeiraBusca = false; return; }   // os que já existiam ele viu na tela ao ligar
        if (novos == 0 || appNaFrente) return;
        NumberFormat brl = NumberFormat.getCurrencyInstance(new Locale("pt", "BR"));
        String titulo = novos == 1 ? "🛵 Novo serviço perto de você" : "🛵 " + novos + " novos serviços perto de você";
        String txt = brl.format(primeiro.optDouble("valor", 0)) + " · " + fmtKm(primeiro.optDouble("km", 0)) + " de rota · a "
                + fmtKm(primeiro.optDouble("dist", 0)) + " de você" + (primeiro.isNull("agendado") ? "" : " · agendado");
        avisar(100 + (int) (System.currentTimeMillis() % 1000), titulo, txt, true);
    }

    private void tratarMeus(JSONArray l, boolean absorver) {
        if (l == null) return;
        for (int i = 0; i < l.length(); i++) {
            JSONObject s = l.optJSONObject(i); if (s == null) continue;
            String id = s.optString("id");
            if (meusVistos.add(id) && !appNaFrente && !absorver)
                avisar(2000 + i, "✅ O serviço #" + s.optLong("numero") + " é seu!", "A empresa escolheu você. Abra o app para ver os detalhes.");
        }
    }

    private static String fmtKm(double km) {
        return km < 1 ? Math.round(km * 1000) + " m" : String.format(new Locale("pt", "BR"), "%.1f km", km);
    }

    private PendingIntent abrirApp() {
        Intent i = new Intent(this, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        return PendingIntent.getActivity(this, 0, i, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }

    private Notification avisoFixo(String t, String txt) {
        Notification.Builder b = Build.VERSION.SDK_INT >= 26 ? new Notification.Builder(this, CANAL_FIXO) : new Notification.Builder(this);
        return b.setSmallIcon(android.R.drawable.ic_menu_mylocation).setContentTitle(t).setContentText(txt)
                .setOngoing(true).setOnlyAlertOnce(true).setPriority(Notification.PRIORITY_LOW).setShowWhen(false)
                .setContentIntent(abrirApp()).build();
    }

    private void atualizarFixo(String t, String txt) {
        if ((t + "|" + txt).equals(ultimoFixo)) return;   // só mexe na notificação quando o texto muda
        ultimoFixo = t + "|" + txt;
        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (nm != null) nm.notify(ID_FIXO, avisoFixo(t, txt));
    }

    private void avisar(int id, String t, String txt) { avisar(id, t, txt, false, CANAL_SERV); }
    private void avisar(int id, String t, String txt, boolean insistente) { avisar(id, t, txt, insistente, CANAL_SERV); }

    /** insistente: o som repete até a pessoa abrir ou dispensar o aviso (serviço novo perto); some sozinho em 45 s. */
    private void avisar(int id, String t, String txt, boolean insistente, String canal) {
        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (nm == null) return;
        Notification.Builder b = Build.VERSION.SDK_INT >= 26 ? new Notification.Builder(this, canal) : new Notification.Builder(this);
        b.setSmallIcon(android.R.drawable.ic_dialog_info).setContentTitle(t).setContentText(txt)
         .setStyle(new Notification.BigTextStyle().bigText(txt))
         .setAutoCancel(true).setContentIntent(abrirApp());
        if (Build.VERSION.SDK_INT < 26) b.setPriority(Notification.PRIORITY_HIGH).setDefaults(Notification.DEFAULT_ALL);
        else if (insistente) b.setTimeoutAfter(45_000);
        Notification n = b.build();
        if (insistente) n.flags |= Notification.FLAG_INSISTENT;
        nm.notify(id, n);
    }

    /** Também usado pelo PushService (aviso de frete novo chega mesmo sem o Disponível ligado). */
    static void criarCanais(Context c) {
        if (Build.VERSION.SDK_INT < 26) return;
        NotificationManager nm = (NotificationManager) c.getSystemService(NOTIFICATION_SERVICE);
        if (nm == null) return;
        NotificationChannel fixo = new NotificationChannel(CANAL_FIXO, "Disponível", NotificationManager.IMPORTANCE_LOW);
        fixo.setSound(null, null); fixo.enableVibration(false); fixo.setShowBadge(false);
        fixo.setDescription("Aviso fixo enquanto você está disponível para receber serviços");
        nm.createNotificationChannel(fixo);
        NotificationChannel serv = new NotificationChannel(CANAL_SERV, "Novos serviços", NotificationManager.IMPORTANCE_HIGH);
        serv.setDescription("Avisa quando aparece serviço perto de você ou quando você é escolhido");
        serv.enableVibration(true);
        serv.setVibrationPattern(new long[]{0, 600, 250, 600, 250, 600});
        serv.enableLights(true);
        serv.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
        serv.setSound(android.net.Uri.parse("android.resource://" + c.getPackageName() + "/raw/alerta"),
            new android.media.AudioAttributes.Builder().setUsage(android.media.AudioAttributes.USAGE_NOTIFICATION_COMMUNICATION_INSTANT)
                .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SONIFICATION).build());
        nm.createNotificationChannel(serv);
        NotificationChannel msg = new NotificationChannel(CANAL_MSG, "Mensagens", NotificationManager.IMPORTANCE_HIGH);
        msg.setDescription("Mensagens do chat do serviço e do suporte");
        msg.enableVibration(true);
        msg.setVibrationPattern(new long[]{0, 300, 200, 300});
        msg.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
        msg.setSound(android.net.Uri.parse("android.resource://" + c.getPackageName() + "/raw/campainha"),
            new android.media.AudioAttributes.Builder().setUsage(android.media.AudioAttributes.USAGE_NOTIFICATION_COMMUNICATION_INSTANT)
                .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SONIFICATION).build());
        nm.createNotificationChannel(msg);
        nm.deleteNotificationChannel(CANAL_FIXO_VELHO);
        nm.deleteNotificationChannel(CANAL_SERV_VELHO3);
        nm.deleteNotificationChannel(CANAL_SERV_VELHO);
        nm.deleteNotificationChannel(CANAL_SERV_VELHO2);
    }

    private void pararTudo() {
        getSharedPreferences(PREFS, MODE_PRIVATE).edit().clear().apply();
        try { if (lm != null) lm.removeUpdates(this); } catch (Exception ignored) {}
        h.removeCallbacksAndMessages(null);
        if (Build.VERSION.SDK_INT >= 24) stopForeground(STOP_FOREGROUND_REMOVE); else stopForeground(true);
        stopSelf();
    }

    @Override
    public void onDestroy() {
        if (vivo == this) vivo = null;
        try {
            if (redeVoltou != null && Build.VERSION.SDK_INT >= 24) {
                android.net.ConnectivityManager cm = (android.net.ConnectivityManager) getSystemService(CONNECTIVITY_SERVICE);
                if (cm != null) cm.unregisterNetworkCallback(redeVoltou);
            }
        } catch (Exception ignored) {}
        try { if (lm != null) lm.removeUpdates(this); } catch (Exception ignored) {}
        if (h != null) h.removeCallbacksAndMessages(null);
        try { if (wl != null && wl.isHeld()) wl.release(); } catch (Exception ignored) {}
        if (fio != null) fio.quitSafely();
        super.onDestroy();
    }
}
