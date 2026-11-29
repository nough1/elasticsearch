#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
REPO_DIR="${SCRIPT_DIR:h:h}"
SKIP_BUILD=false

if [[ "${1:-}" == "--skip-build" ]]; then
    SKIP_BUILD=true
elif [[ -n "${1:-}" ]]; then
    print -u2 "用法: $0 [--skip-build]"
    exit 2
fi

if [[ "$(uname -s)" != "Darwin" ]]; then
    print -u2 '当前初始化脚本仅支持 macOS。'
    exit 1
fi

if [[ -z "${JDK16_HOME:-}" ]]; then
    JDK16_HOME=$(/usr/libexec/java_home -v 16 2>/dev/null) || {
        print -u2 '未找到 JDK 16，请安装 Temurin 16.0.2，或设置 JDK16_HOME。'
        exit 1
    }
fi

JDK_VERSION_OUTPUT=$("$JDK16_HOME/bin/java" -version 2>&1)
if [[ "$JDK_VERSION_OUTPUT" != *'16.0.2'* ]]; then
    print -u2 "需要 JDK 16.0.2，当前是：${JDK_VERSION_OUTPUT%%$'\n'*}"
    exit 1
fi

case "$(uname -m)" in
    x86_64)
        ES_ARCH=x64
        ARCHIVE_PROJECT=darwin-tar
        BUILD_TASK=:distribution:archives:buildDarwin
        ;;
    arm64)
        ES_ARCH=aarch64
        ARCHIVE_PROJECT=darwin-aarch64-tar
        BUILD_TASK=:distribution:archives:buildDarwinAarch64
        ;;
    *)
        print -u2 "不支持的 Mac 架构：$(uname -m)"
        exit 1
        ;;
esac

LOCAL_JDK_REPO="$REPO_DIR/.gradle/jdk-repo"
JDK_ARTIFACT="$LOCAL_JDK_REPO/jdk-16.0.2+7/mac/$ES_ARCH/jdk/hotspot/normal/adoptium"

if [[ ! -f "$JDK_ARTIFACT" ]]; then
    print '正在从本机 JDK 16.0.2 生成 Gradle 离线 JDK 包……'
    mkdir -p "${JDK_ARTIFACT:h}"
    TEMP_DIR=$(mktemp -d)
    trap 'rm -rf "$TEMP_DIR"' EXIT
    ln -s "${JDK16_HOME:h:h}" "$TEMP_DIR/jdk-16.0.2+7"
    COPYFILE_DISABLE=1 tar -chzf "$JDK_ARTIFACT" -C "$TEMP_DIR" jdk-16.0.2+7
    rm -rf "$TEMP_DIR"
    trap - EXIT
fi

cd "$REPO_DIR"
export JAVA_HOME="$JDK16_HOME"
export PATH="$JDK16_HOME/bin:$PATH"
export LC_ALL=en_US.UTF-8
export LANG=en_US.UTF-8

if [[ "$SKIP_BUILD" == false ]]; then
    ./gradlew \
        -I "$SCRIPT_DIR/es-7.14.2-compat.gradle" \
        -DlocalEsJdkRepo="$LOCAL_JDK_REPO" \
        "$BUILD_TASK"
fi

ES_HOME="$REPO_DIR/distribution/archives/$ARCHIVE_PROJECT/build/install/elasticsearch-7.14.2-SNAPSHOT"
if [[ ! -d "$ES_HOME/lib" ]]; then
    print -u2 "找不到构建结果：$ES_HOME"
    print -u2 "请去掉 --skip-build 后重新执行。"
    exit 1
fi

RUNTIME_DIR="$REPO_DIR/.gradle/local-ide"
mkdir -p "$RUNTIME_DIR/config" "$RUNTIME_DIR/data" "$RUNTIME_DIR/logs" "$RUNTIME_DIR/tmp"
if [[ ! -f "$RUNTIME_DIR/config/elasticsearch.yml" ]]; then
    cp -R "$ES_HOME/config/." "$RUNTIME_DIR/config/"
fi

if [[ ! -f "$RUNTIME_DIR/config/elasticsearch.keystore" ]]; then
    ES_JAVA_HOME="$JDK16_HOME" ES_PATH_CONF="$RUNTIME_DIR/config" \
        "$ES_HOME/bin/elasticsearch-keystore" create
fi

mkdir -p "$REPO_DIR/.idea/runConfigurations"

cat > "$REPO_DIR/.idea/es-local-debug.iml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<module type="JAVA_MODULE" version="4">
  <component name="NewModuleRootManager" inherit-compiler-output="false">
    <output url="file://$MODULE_DIR$/../server/build/classes/java/main" />
    <exclude-output />
    <content url="file://$MODULE_DIR$/../server">
      <sourceFolder url="file://$MODULE_DIR$/../server/src/main/java" isTestSource="false" />
      <excludeFolder url="file://$MODULE_DIR$/../server/build" />
    </content>
    <orderEntry type="inheritedJdk" />
    <orderEntry type="sourceFolder" forTests="false" />
  </component>
</module>
EOF

MODULE_ENTRY='      <module fileurl="file://$PROJECT_DIR$/.idea/es-local-debug.iml" filepath="$PROJECT_DIR$/.idea/es-local-debug.iml" />'
MODULES_FILE="$REPO_DIR/.idea/modules.xml"
if [[ ! -f "$MODULES_FILE" ]]; then
    cat > "$MODULES_FILE" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<project version="4">
  <component name="ProjectModuleManager">
    <modules>
$MODULE_ENTRY
    </modules>
  </component>
</project>
EOF
elif ! grep -q 'es-local-debug.iml' "$MODULES_FILE"; then
    MODULES_TEMP=$(mktemp)
    awk -v entry="$MODULE_ENTRY" '/<\/modules>/{print entry} {print}' "$MODULES_FILE" > "$MODULES_TEMP"
    mv "$MODULES_TEMP" "$MODULES_FILE"
fi

RUN_CONFIG="$REPO_DIR/.idea/runConfigurations/Local_Elasticsearch.xml"
cat > "$RUN_CONFIG" <<EOF
<component name="ProjectRunConfigurationManager">
  <configuration default="false" name="Local Elasticsearch" type="Application" factoryName="Application">
    <option name="ALTERNATIVE_JRE_PATH" value="$JDK16_HOME" />
    <option name="ALTERNATIVE_JRE_PATH_ENABLED" value="true" />
    <option name="MAIN_CLASS_NAME" value="org.elasticsearch.bootstrap.Elasticsearch" />
    <option name="PROGRAM_PARAMETERS" value="-Ediscovery.type=single-node -Expack.security.enabled=false -Epath.data=\$PROJECT_DIR\$/.gradle/local-ide/data -Epath.logs=\$PROJECT_DIR\$/.gradle/local-ide/logs" />
    <option name="VM_PARAMETERS" value="-Xms512m -Xmx512m -XX:+UseG1GC -Djava.io.tmpdir=\$PROJECT_DIR\$/.gradle/local-ide/tmp -XX:+HeapDumpOnOutOfMemoryError -Djava.awt.headless=true -Dfile.encoding=UTF-8 -Djna.nosys=true -Dio.netty.noUnsafe=true -Dio.netty.noKeySetOptimization=true -Dio.netty.recycler.maxCapacityPerThread=0 -Dio.netty.allocator.numDirectArenas=0 -Dlog4j.shutdownHookEnabled=false -Dlog4j2.disable.jmx=true -Djava.locale.providers=SPI,COMPAT -Des.path.home=\$PROJECT_DIR\$/distribution/archives/$ARCHIVE_PROJECT/build/install/elasticsearch-7.14.2-SNAPSHOT -Des.path.conf=\$PROJECT_DIR\$/.gradle/local-ide/config -Des.distribution.type=tar" />
    <option name="WORKING_DIRECTORY" value="\$PROJECT_DIR\$/distribution/archives/$ARCHIVE_PROJECT/build/install/elasticsearch-7.14.2-SNAPSHOT" />
    <module name="es-local-debug" />
    <classpathModifications>
EOF

for jar_file in "$ES_HOME"/lib/*.jar; do
    relative_jar="${jar_file#$REPO_DIR/}"
    print "      <entry path=\"\$PROJECT_DIR\$/...\" />" | sed "s|\.\.\.|$relative_jar|" >> "$RUN_CONFIG"
done

cat >> "$RUN_CONFIG" <<'EOF'
    </classpathModifications>
    <method v="2" />
  </configuration>
</component>
EOF

print
print '本地 IDEA 调试配置已生成。'
print '在 IDEA 中执行 File → Synchronize，然后选择 Local Elasticsearch 并点击 Debug。'
