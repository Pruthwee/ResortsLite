# ---- Build stage: Maven on Java 8 ----
FROM maven:3.8.6-openjdk-8-slim AS builder
WORKDIR /workspace

# Resolve dependencies first so this layer is cached until the pom changes
COPY pom.xml .
RUN mvn -B dependency:go-offline

COPY src ./src
RUN mvn -B clean package -DskipTests

# Empty directories the application writes to (REPORT_PATH and BACKUP_PATH)
RUN mkdir -p /dirs/reports /dirs/backups

# ---- Runtime stage ----
FROM amazoncorretto:8
WORKDIR /app

# spring-boot-maven-plugin repackages a runnable jar, so java -jar starts it
COPY --from=builder --chown=1001:1001 /workspace/target/*.jar app.jar
COPY --from=builder --chown=1001:1001 /dirs/ /app/

ENV JAVA_OPTS="-Xmx512m -Xms256m -XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0 -Dfile.encoding=UTF-8 -Duser.timezone=UTC" \
    TZ=UTC \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    SPRING_PROFILES_ACTIVE=prod \
    LOGGING_LEVEL_ROOT=INFO \
    REPORT_PATH=/app/reports \
    BACKUP_PATH=/app/backups

# Non-root user (numeric id, no package manager needed)
USER 1001:1001

EXPOSE 8080

# exec makes java the first process so it receives SIGTERM for a graceful shutdown
ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -jar app.jar"]
