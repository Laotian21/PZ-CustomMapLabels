import java.io.File;
import java.io.FileInputStream;
import java.io.InputStreamReader;
import java.io.Reader;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.nio.charset.StandardCharsets;

/**
 * Reflection-based Kahlua2 runner: compiles with any JDK (e.g. JDK 17/21) and executes
 * against Project Zomboid's bundled JRE 25 + projectzomboid.jar Kahlua2 VM.
 */
public class KahluaRunner {
    public static void main(String[] args) throws Exception {
        boolean batch = args.length >= 3 && "--multi".equals(args[2]);
        if (args.length < 2 || (!batch && args.length > 3)) {
            System.err.println("Usage: KahluaRunner <luaClientDirs(path-sep)> <testScript> [benchmark.lua | --multi <script> ...]");
            System.exit(2);
        }
        if (!batch) {
            runOne(args);
            return;
        }
        // A new environment, thread, module cache and fixtures per file.
        // Restarting the JVM for each script would dominate the gate time.
        int passed = 0, failed = 0;
        for (int i = 1; i < args.length; i++) {
            if (i == 2) continue;
            String name = new File(args[i]).getName();
            try {
                runOne(new String[] {args[0], args[i]});
                System.out.println("[Kahlua PASS] " + name);
                passed++;
            } catch (Exception | AssertionError e) {
                System.err.println("[Kahlua FAIL] " + name);
                e.printStackTrace();
                failed++;
            }
        }
        System.out.printf("Kahlua scripts: %d/%d%n", passed, passed + failed);
        if (failed != 0) System.exit(1);
    }

    private static void runOne(String[] args) throws Exception {
        String[] rawDirs = args[0].split(java.util.regex.Pattern.quote(File.pathSeparator));
        final File[] clientDirs = new File[rawDirs.length];
        for (int i = 0; i < rawDirs.length; i++) {
            clientDirs[i] = new File(rawDirs[i]).getAbsoluteFile();
        }
        final File testFile = new File(args[1]).getAbsoluteFile();

        Class<?> platformCls = Class.forName("se.krka.kahlua.j2se.J2SEPlatform");
        Class<?> platformIface = Class.forName("se.krka.kahlua.vm.Platform");
        Class<?> tableIface = Class.forName("se.krka.kahlua.vm.KahluaTable");
        Class<?> threadCls = Class.forName("se.krka.kahlua.vm.KahluaThread");
        Class<?> compilerCls = Class.forName("se.krka.kahlua.luaj.compiler.LuaCompiler");
        Class<?> javaFuncIface = Class.forName("se.krka.kahlua.vm.JavaFunction");

        Object platform = platformCls.getDeclaredConstructor().newInstance();
        final Object env = platformCls.getMethod("newEnvironment").invoke(platform);
        final Object loaded = platformCls.getMethod("newTable").invoke(platform);
        final Object thread = threadCls
            .getConstructor(java.io.PrintStream.class, platformIface, tableIface)
            .newInstance(System.out, platform, env);

        final Method rawset = tableIface.getMethod("rawset", Object.class, Object.class);
        final Method rawget = tableIface.getMethod("rawget", Object.class);
        final Method loadis = compilerCls.getMethod("loadis", Reader.class, String.class, tableIface);
        final Method pcall = threadCls.getMethod("pcall", Object.class, Object[].class);

        Object requireFn = Proxy.newProxyInstance(
            javaFuncIface.getClassLoader(),
            new Class<?>[] { javaFuncIface },
            new InvocationHandler() {
                @Override
                public Object invoke(Object proxy, Method method, Object[] mArgs) throws Throwable {
                    if (!"call".equals(method.getName())) {
                        return method.invoke(this, mArgs);
                    }
                    Object callFrame = mArgs[0];
                    Method getArg = callFrame.getClass().getMethod("get", int.class);
                    Method push = callFrame.getClass().getMethod("push", Object.class);

                    String modName = (String) getArg.invoke(callFrame, 0);
                    // Test the generated files with a fresh compile, just like B42 reloadLuaFile.
                    boolean reload = modName.matches("media/lua/client/generated/CML_[A-Za-z]+[.]lua");
                    if (reload) modName = modName.substring("media/lua/client/".length(), modName.length()-4);
                    Object cached = reload ? null : rawget.invoke(loaded, modName);
                    if (cached != null) {
                        push.invoke(callFrame, cached);
                        return 1;
                    }
                    File target = null;
                    for (File dir : clientDirs) {
                        File cand = new File(dir, modName.replace('.', '/') + ".lua");
                        if (cand.exists()) {
                            target = cand;
                            break;
                        }
                        cand = new File(dir, modName + ".lua");
                        if (cand.exists()) {
                            target = cand;
                            break;
                        }
                    }
                    if (target == null) {
                        throw new RuntimeException("require(): module not found: " + modName + " in " + args[0]);
                    }
                    try (InputStreamReader reader = new InputStreamReader(new FileInputStream(target), StandardCharsets.UTF_8)) {
                        Object closure = loadis.invoke(null, reader, target.getName(), env);
                        Object[] ret = (Object[]) pcall.invoke(thread, closure, new Object[0]);
                        if (!(Boolean) ret[0]) {
                            throw new RuntimeException(
                                "Error loading " + modName + ": " + ret[1] + "\n" + (ret.length > 2 ? ret[2] : "")
                            );
                        }
                        Object exported = (ret.length > 1 && ret[1] != null) ? ret[1] : Boolean.TRUE;
                        rawset.invoke(loaded, modName, exported);
                        push.invoke(callFrame, exported);
                        return 1;
                    }
                }
            }
        );

        rawset.invoke(env, "require", requireFn);
        rawset.invoke(env, "reloadLuaFile", requireFn);

        // Inject authentic Java UTF-16 Unicode fixtures directly into Kahlua globals
        // (mirrors BufferedReader.readLine() and Clipboard.getClipboard() inside real PZ B42).
        Object fixtures = platformCls.getMethod("newTable").invoke(platform);
        rawset.invoke(fixtures, "CN_MULDRAUGH", "\u9a6c\u5c14\u5fb7\u52b3");
        rawset.invoke(fixtures, "CN_ZHONGWEN", "\u4e2d\u6587");
        rawset.invoke(fixtures, "EMOJI_GRIN", "\uD83D\uDE00");
        rawset.invoke(fixtures, "BOM_JSON",
            "\uFEFF{\"raw\":\"\u9a6c\u5c14\u5fb7\u52b3\",\"esc\":\"\\u4E2D\\u6587\",\"emoji\":\"\\uD83D\\uDE00\"}"
        );
        rawset.invoke(fixtures, "RAW_CN_PACK_JSON",
            "{\"schemaVersion\":1,\"packId\":\"cn_fixture\",\"name\":{\"en\":\"CN Pack\",\"cn\":\"\u4e2d\u6587\u6807\u6ce8\u5305\"},"
            + "\"author\":\"\u65e0\u804a\u7684\u6800\u5b50\",\"version\":\"1.0.0\",\"defaultEnabled\":true,"
            + "\"regions\":[{\"id\":\"muldraugh\",\"name\":{\"en\":\"Muldraugh\",\"cn\":\"\u9a6c\u5c14\u5fb7\u52b3\"},"
            + "\"defaultEnabled\":true,\"scope\":{\"type\":\"vanilla\",\"modIds\":[]},"
            + "\"symbols\":[{\"id\":\"s1\",\"kind\":\"text\",\"text\":\"\u5e9f\u8f66\u573a\",\"x\":10760,\"y\":10485},"
            + "{\"id\":\"s2\",\"kind\":\"texture\",\"symbolId\":\"car\",\"x\":10760,\"y\":10510,\"scale\":0.7}]}]}"
        );
        rawset.invoke(fixtures, "RAW_LONE_HIGH_SURROGATE_JSON", "\"bad" + "\uD83D" + "end\"");
        rawset.invoke(fixtures, "RAW_LONE_LOW_SURROGATE_JSON", "\"bad" + "\uDE00" + "end\"");
        rawset.invoke(fixtures, "NON_ASCII_PACK_ID", "caf\u00e9");
        rawset.invoke(env, "CML_JAVA_FIXTURES", fixtures);
        if (args.length == 3) {
            // Expose timers only in the optional benchmark, never during normal tests.
            for (String name : new String[]{"benchClock", "benchHeap"}) {
                Object fn = Proxy.newProxyInstance(javaFuncIface.getClassLoader(),
                    new Class<?>[]{javaFuncIface}, (proxy, method, params) -> {
                        if (!"call".equals(method.getName())) return method.invoke(name, params);
                        Object frame = params[0];
                        double metric;
                        if ("benchClock".equals(name)) {
                            metric = System.nanoTime() / 1_000_000.0;
                        } else {
                            System.gc();
                            Runtime rt = Runtime.getRuntime();
                            metric = (rt.totalMemory() - rt.freeMemory()) / 1024.0;
                        }
                        frame.getClass().getMethod("push", Object.class).invoke(frame, metric);
                        return 1;
                    });
                rawset.invoke(env, name, fn);
            }
            try (Reader reader = new InputStreamReader(new FileInputStream(args[2]), StandardCharsets.UTF_8)) {
                rawset.invoke(env, "CML_BENCH", loadis.invoke(null, reader, args[2], env));
            }
        }

        try (InputStreamReader reader = new InputStreamReader(new FileInputStream(testFile), StandardCharsets.UTF_8)) {
            Object closure = loadis.invoke(null, reader, testFile.getName(), env);
            Object[] ret = (Object[]) pcall.invoke(thread, closure, new Object[0]);
            if (!(Boolean) ret[0]) {
                System.err.println("LUA TEST FAILED: " + ret[1]);
                if (ret.length > 2 && ret[2] != null) {
                    System.err.println(ret[2]);
                }
                throw new AssertionError(testFile.getName());
            }
        }
    }
}
