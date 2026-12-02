# ===========================================
# Stage 1 - BUILD
# ===========================================

FROM maven:3.9-eclipse-temurin-21 AS Builder

WORKDIR /app

COPY pom.xml .
RUN mvn dependency:go-offline -B

COPY src ./src
RUN mvn clean package -DskipTests -B

# ===========================================
# Stage 1 - Runtime
# ===========================================

FROM eclipse-temurin:21-jre-alpine

# Utente non-root per sicurezza
RUN addgroup -S appgroup && adduser -S appuser -G appgroup

USER appuser

WORKDIR /app

# Copia solo il jar dallo stage 1 ove stata eseguita la compilazione

COPY --from=builder /app/target/*.jar app.jar

EXPOSE 8080
ENV JAVA_OPTS="-Xms512m -Xmx1024m"
ENV SPRING_PROFILES_ACTIVE=prod

ENTRYPOINT [ "sh", "-c", "java $JAVA_OPTS -jar app.jar" ]

