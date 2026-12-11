import java.lang.reflect.*;

public class Doer {
    static final String CALLER = "com.android.shell";

    static Object iam() throws Exception {
        return Class.forName("android.app.ActivityManager").getMethod("getService").invoke(null);
    }

    static Object intent(String action, String pkg) throws Exception {
        Class<?> c = Class.forName("android.content.Intent");
        Object o = c.getConstructor(String.class).newInstance(action);
        if (pkg != null && pkg.length() > 0) {
            c.getMethod("setPackage", String.class).invoke(o, pkg);
        }
        return o;
    }

    static void startApp(String pkg) throws Exception {
        Class<?> ic = Class.forName("android.content.Intent");
        Object i = intent("android.intent.action.MAIN", pkg);
        ic.getMethod("addCategory", String.class).invoke(i, "android.intent.category.LAUNCHER");
        ic.getMethod("addFlags", int.class).invoke(i, Integer.valueOf(268435456));
        Class<?> m = Class.forName("android.app.ActivityManager");
        Method mth = Class.forName("android.app.IActivityManager").getMethod("startActivity",
                Class.forName("android.app.IApplicationThread"),
                String.class, ic, String.class,
                Class.forName("android.os.IBinder"), String.class,
                int.class, int.class,
                Class.forName("android.app.ProfilerInfo"),
                Class.forName("android.os.Bundle"));
        Object r = mth.invoke(iam(), null, CALLER, i, null, null, null, -1, 0, null, null);
        System.out.println("startActivity=" + r);
    }

    static void startSvc(String action, String pkg, boolean fg, String extras) throws Exception {
        Class<?> ic = Class.forName("android.content.Intent");
        Object i = intent(action, pkg);
        if (extras != null && extras.length() > 0) {
            for (String kv : extras.split(",")) {
                int eq = kv.indexOf('=');
                if (eq <= 0) continue;
                String k = kv.substring(0, eq).trim();
                String v = kv.substring(eq + 1).trim();
                if (v.startsWith("int:")) {
                    ic.getMethod("putExtra", String.class, int.class)
                            .invoke(i, k, Integer.valueOf(v.substring(4).trim()));
                } else if (v.startsWith("str:")) {
                    ic.getMethod("putExtra", String.class, String.class)
                            .invoke(i, k, v.substring(4));
                }
            }
        }
        Method mth = Class.forName("android.app.IActivityManager").getMethod("startService",
                Class.forName("android.app.IApplicationThread"),
                ic, String.class, boolean.class, String.class, String.class, int.class);
        Object r = mth.invoke(iam(), null, i, null, Boolean.valueOf(fg), CALLER, null, Integer.valueOf(0));
        System.out.println("startService=" + r);
    }

    static void dnd(String mode) throws Exception {
        if ("list".equals(mode)) {
            Class<?> inm0 = Class.forName("android.app.INotificationManager");
            for (Method m : inm0.getMethods()) {
                if (m.getName().toLowerCase().contains("zen")) {
                    System.out.println("  " + m.getName() + " / " + java.util.Arrays.toString(m.getParameterTypes()));
                }
            }
            return;
        }
        Object nm = Class.forName("android.os.ServiceManager")
                .getMethod("getService", String.class).invoke(null, "notification");
        Object iface = Class.forName("android.app.INotificationManager$Stub")
                .getMethod("asInterface", Class.forName("android.os.IBinder"))
                .invoke(null, nm);
        Class<?> inm = Class.forName("android.app.INotificationManager");
        int cur = (Integer) inm.getMethod("getZenMode").invoke(iface);
        if ("status".equals(mode)) { System.out.println("zenMode=" + cur); return; }
        int want;
        if ("on".equals(mode)) want = 1;
        else if ("off".equals(mode)) want = 0;
        else want = (cur == 1) ? 0 : 1;
        inm.getMethod("setZenMode", int.class, Class.forName("android.net.Uri"), String.class, boolean.class)
                .invoke(iface, Integer.valueOf(want), null, "sidekey", Boolean.TRUE);
        System.out.println("zenMode " + cur + " -> " + want);
    }

    public static void main(String[] args) {
        try {
            String op = args[0];
            if (op.equals("start")) {
                startApp(args[1]);
            } else if (op.equals("svc")) {
                startSvc(args[1], args[2], args.length > 3 && args[3].equals("fg"),
                        args.length > 4 ? args[4] : "");
            } else if (op.equals("dnd")) {
                dnd(args.length > 1 ? args[1] : "toggle");
            } else {
                System.out.println("unknown op " + op);
            }
        } catch (Throwable t) {
            System.out.println("ERR " + t);
            Throwable c = t.getCause();
            if (c != null) System.out.println("CAUSE " + c);
        }
    }
}
