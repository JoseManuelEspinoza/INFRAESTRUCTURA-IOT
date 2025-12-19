# outputs.tf

# URLs de los Repositorios
output "ecr_repo_registro" {
  value       = aws_ecr_repository.repo_registro.repository_url
  description = "URL del ECR para la API de Registro"
}

output "ecr_repo_lista" {
  value       = aws_ecr_repository.repo_lista.repository_url
  description = "URL del ECR para la API de Listado"
}

# Endpoint de Base de Datos
output "db_endpoint" {
  value       = aws_db_instance.iot_db.address
  description = "Host de la base de datos RDS"
}

# Comandos para obtener las URLs de los balanceadores (Load Balancers)
output "comando_ver_ips" {
  value       = "kubectl get services"
  description = "Ejecuta este comando para ver las 'EXTERNAL-IP' de tus dos APIs"
}