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
        if (args.length < 2) {
            System.err.println("Usage: KahluaRunner <luaClientDir> <testScript>");
            System.exit(2);
        }
        final File clientDir = new File(args[0]).getAbsoluteFile();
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
                    Object cached = rawget.invoke(loaded, modName);
                    if (cached != null) {
                        push.invoke(callFrame, cached);
                        return 1;
                    }
                    File target = new File(clientDir, modName.replace('.', '/') + ".lua");
                    if (!target.exists()) {
                        target = new File(clientDir, modName + ".lua");
                    }
                    if (!target.exists()) {
                        throw new RuntimeException("require(): module not found: " + modName + " (" + target + ")");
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

        try (InputStreamReader reader = new InputStreamReader(new FileInputStream(testFile), StandardCharsets.UTF_8)) {
            Object closure = loadis.invoke(null, reader, testFile.getName(), env);
            Object[] ret = (Object[]) pcall.invoke(thread, closure, new Object[0]);
            if (!(Boolean) ret[0]) {
                System.err.println("LUA TEST FAILED: " + ret[1]);
                if (ret.length > 2 && ret[2] != null) {
                    System.err.println(ret[2]);
                }
                System.exit(1);
            }
        }
    }
}
