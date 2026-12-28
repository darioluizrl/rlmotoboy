package br.com.soltoupegou;

import android.app.Notification;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.os.Build;

import com.google.firebase.messaging.FirebaseMessagingService;
import com.google.firebase.messaging.RemoteMessage;

import java.util.Map;

/**
 * Aviso de frete novo pelo Firebase Cloud Messaging.
 *
 * Antes, o motoboy só ficava sabendo de um frete se estivesse com o app aberto ou com o
 * "Disponível" ligado (o DispService consulta o banco a cada 30 s). Quem estava com o
 * Disponível desligado nunca era avisado, e o frete acabava cancelado sem proposta.
 *
 * Agora, quando um frete é solto, a função "aviso-frete" do Supabase manda uma mensagem
 * só de dados (sem "notification") para os aparelhos dos motoboys aprovados. Mensagem só de
 * dados cai aqui mesmo com o app fechado, e quem monta o aviso é o app, no canal
 * "Novos serviços" (mesmo som e vibração do aviso de sempre).
 */
public class PushService extends FirebaseMessagingService {
    static final String PREFS = "sp_push";

    /** Último token do aparelho. A página pega pela ponte (SPNativo.pushToken) e salva no banco. */
    static void guardarToken(Context c, String t) {
        if (t == null || t.isEmpty()) return;
        c.getSharedPreferences(PREFS, MODE_PRIVATE).edit().putString("token", t).apply();
    }

    static String token(Context c) {
        return c.getSharedPreferences(PREFS, MODE_PRIVATE).getString("token", "");
    }

    @Override
    public void onNewToken(String t) {
        guardarToken(this, t);
    }

    @Override
    public void onMessageReceived(RemoteMessage m) {
        Map<String, String> d = m.getData();
        if (d == null || !"frete_novo".equals(d.get("tipo"))) return;
        // Com o Disponível ligado o DispService já avisa (com raio e lista); não avisa duas vezes.
        if (DispService.ligado(this)) return;
        // App aberto na frente: a própria tela mostra o frete.
        if (DispService.appNaFrente) return;
        String titulo = limpar(d.get("titulo"), "🛵 Frete novo no Soltou, Pegou");
        String texto = limpar(d.get("texto"), "Abra o app e ligue o Disponível para mandar sua proposta.");
        String sid = d.get("servico_id");
        avisar(this, 7000 + Math.abs((sid == null ? "" : sid).hashCode() % 100000), titulo, texto);
    }

    private static String limpar(String s, String padrao) {
        if (s == null) return padrao;
        s = s.trim();
        if (s.isEmpty()) return padrao;
        return s.length() > 200 ? s.substring(0, 200) : s;
    }

    private static void avisar(Context c, int id, String t, String txt) {
        DispService.criarCanais(c);
        NotificationManager nm = (NotificationManager) c.getSystemService(NOTIFICATION_SERVICE);
        if (nm == null) return;
        Intent i = new Intent(c, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        PendingIntent abrir = PendingIntent.getActivity(c, 0, i, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        Notification.Builder b = Build.VERSION.SDK_INT >= 26
            ? new Notification.Builder(c, DispService.CANAL_SERV) : new Notification.Builder(c);
        b.setSmallIcon(android.R.drawable.ic_dialog_info).setContentTitle(t).setContentText(txt)
         .setStyle(new Notification.BigTextStyle().bigText(txt))
         .setAutoCancel(true).setContentIntent(abrir);
        if (Build.VERSION.SDK_INT < 26) b.setPriority(Notification.PRIORITY_HIGH).setDefaults(Notification.DEFAULT_ALL);
        else b.setTimeoutAfter(10 * 60_000);
        nm.notify(id, b.build());
    }
}
