#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_DIR=$(cd -- "$SCRIPT_DIR/../.." && pwd)
SKIP_BUILD=false

if [[ "${1:-}" == "--skip-build" ]]; then
    SKIP_BUILD=true
elif [[ -n "${1:-}" ]]; then
    echo "用法: $0 [--skip-build]" >&2
    exit 2
fi

OS_NAME=$(uname -s)
MACHINE_ARCH=$(uname -m)

case "$OS_NAME" in
    Darwin)
        ES_PLATFORM=mac
        ES_LOCALE=en_US.UTF-8
        if [[ -z "${JDK16_HOME:-}" ]]; then
            JDK16_HOME=$(/usr/libexec/java_home -v 16 2>/dev/null) || {
                echo '未找到 JDK 16，请安装 Temurin 16.0.2，或设置 JDK16_HOME。' >&2
                exit 1
            }
        fi
        ;;
    Linux)
        ES_PLATFORM=linux
        ES_LOCALE=C.UTF-8
        if [[ -z "${JDK16_HOME:-}" ]]; then
            if [[ -n "${JAVA_HOME:-}" && -x "$JAVA_HOME/bin/java" ]]; then
                JDK16_HOME=$JAVA_HOME
            else
                echo 'Ubuntu/Linux 上请把 JDK16_HOME 设置为 JDK 16.0.2 的根目录。' >&2
                echo '例如：export JDK16_HOME=/usr/lib/jvm/temurin-16-jdk-amd64' >&2
                exit 1
            fi
        fi
        ;;
    *)
        echo "当前仅支持 macOS 和 Linux，检测到：$OS_NAME" >&2
        exit 1
        ;;
esac

if [[ ! -x "$JDK16_HOME/bin/java" ]]; then
    echo "JDK16_HOME 无效，找不到：$JDK16_HOME/bin/java" >&2
    exit 1
fi

JDK_VERSION_OUTPUT=$("$JDK16_HOME/bin/java" -version 2>&1)
if [[ "$JDK_VERSION_OUTPUT" != *'16.0.2'* ]]; then
    echo "需要 JDK 16.0.2，当前是：${JDK_VERSION_OUTPUT%%$'\n'*}" >&2
    exit 1
fi

case "$OS_NAME:$MACHINE_ARCH" in
    Darwin:x86_64)
        ES_ARCH=x64
        ARCHIVE_PROJECT=darwin-tar
        BUILD_TASK=:distribution:archives:buildDarwin
        JDK_SOURCE_ROOT=$(cd -- "$JDK16_HOME/../.." && pwd)
        ;;
    Darwin:arm64)
        ES_ARCH=aarch64
        ARCHIVE_PROJECT=darwin-aarch64-tar
        BUILD_TASK=:distribution:archives:buildDarwinAarch64
        JDK_SOURCE_ROOT=$(cd -- "$JDK16_HOME/../.." && pwd)
        ;;
    Linux:x86_64|Linux:amd64)
        ES_ARCH=x64
        ARCHIVE_PROJECT=linux-tar
        BUILD_TASK=:distribution:archives:buildLinux
        JDK_SOURCE_ROOT=$(cd -- "$JDK16_HOME" && pwd)
        ;;
    Linux:aarch64|Linux:arm64)
        ES_ARCH=aarch64
        ARCHIVE_PROJECT=linux-aarch64-tar
        BUILD_TASK=:distribution:archives:buildLinuxAarch64
        JDK_SOURCE_ROOT=$(cd -- "$JDK16_HOME" && pwd)
        ;;
    *)
        echo "不支持的系统架构：$OS_NAME $MACHINE_ARCH" >&2
        exit 1
        ;;
esac

LOCAL_JDK_REPO="$REPO_DIR/.gradle/jdk-repo"
JDK_ARTIFACT="$LOCAL_JDK_REPO/jdk-16.0.2+7/$ES_PLATFORM/$ES_ARCH/jdk/hotspot/normal/adoptium"

if [[ ! -f "$JDK_ARTIFACT" ]]; then
    echo '正在从本机 JDK 16.0.2 生成 Gradle 离线 JDK 包……'
    mkdir -p "$(dirname -- "$JDK_ARTIFACT")"
    TEMP_DIR=$(mktemp -d)
    trap 'rm -rf "$TEMP_DIR"' EXIT
    ln -s "$JDK_SOURCE_ROOT" "$TEMP_DIR/jdk-16.0.2+7"
    COPYFILE_DISABLE=1 tar -chzf "$JDK_ARTIFACT" -C "$TEMP_DIR" jdk-16.0.2+7
    rm -rf "$TEMP_DIR"
    trap - EXIT
fi

cd "$REPO_DIR"
export JAVA_HOME="$JDK16_HOME"
export PATH="$JDK16_HOME/bin:$PATH"
export LC_ALL="$ES_LOCALE"
export LANG="$ES_LOCALE"

if [[ "$SKIP_BUILD" == false ]]; then
    ./gradlew \
        -I "$SCRIPT_DIR/es-7.14.2-compat.gradle" \
        -DlocalEsJdkRepo="$LOCAL_JDK_REPO" \
        "$BUILD_TASK"
fi

ES_HOME="$REPO_DIR/distribution/archives/$ARCHIVE_PROJECT/build/install/elasticsearch-7.14.2-SNAPSHOT"
if [[ ! -d "$ES_HOME/lib" ]]; then
    echo "找不到构建结果：$ES_HOME" >&2
    echo '请去掉 --skip-build 后重新执行。' >&2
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
    relative_jar=${jar_file#"$REPO_DIR/"}
    printf '      <entry path="$PROJECT_DIR$/%s" />\n' "$relative_jar" >> "$RUN_CONFIG"
done

cat >> "$RUN_CONFIG" <<'EOF'
    </classpathModifications>
    <method v="2" />
  </configuration>
</component>
EOF

echo
echo '本地 IDEA 调试配置已生成。'
echo '在 IDEA 中执行 File → Synchronize，然后选择 Local Elasticsearch 并点击 Debug。'
