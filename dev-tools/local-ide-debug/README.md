# Elasticsearch 7.14.2 本地 IDEA 调试

此目录用于在 macOS 上构建 Elasticsearch 7.14.2，并生成由 IDEA 直接启动的
`Local Elasticsearch` Application 配置。它不使用 Remote JVM Debug，也不需要
5005 端口。

## 前置条件

- macOS x86_64 或 Apple Silicon
- Temurin/OpenJDK 16.0.2
- IntelliJ IDEA

如果 JDK 16 不在 macOS 的标准安装目录，可以设置：

```bash
export JDK16_HOME=/path/to/jdk-16.0.2/Contents/Home
```

## 初始化和构建

在仓库根目录运行：

```bash
./dev-tools/local-ide-debug/setup.sh
```

脚本会完成以下操作：

1. 从本机 JDK 生成 `.gradle/jdk-repo`，避免依赖已经失效的历史下载地址；
2. 替换已经从原仓库移除的 Docker Compose Gradle 插件坐标；
3. 构建当前 Mac 架构的 Elasticsearch 发行包；
4. 在 `.idea` 下生成无重复依赖的本地 Application 调试配置；
5. 在 `.gradle/local-ide` 下创建独立的配置、数据、日志和临时目录。

脚本生成的 JDK 包、运行数据和 IDEA 机器相关配置均被 Git 忽略。

## 调试

1. 在 IDEA 中执行 `File → Synchronize`；
2. 选择顶部的 `Local Elasticsearch`；
3. 在源码中设置断点；
4. 点击 Debug；
5. 等待日志出现 `started`，然后直接请求本机 ES：

```bash
curl --noproxy '*' http://127.0.0.1:9200/
```

如果终端配置了 HTTP 代理，建议将 `localhost,127.0.0.1,::1` 加入 `NO_PROXY`。

修改源码后再次运行 `setup.sh`，Gradle 会执行增量构建，然后重新启动 Debug。

如果发行包已经构建，只需要重新生成 IDEA 配置，可以执行：

```bash
./dev-tools/local-ide-debug/setup.sh --skip-build
```
