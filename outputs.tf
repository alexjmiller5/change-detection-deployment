output "instance_public_ip" {
  value       = oci_core_instance.changedetection.public_ip
  description = "Public IP of the changedetection Oracle Cloud instance"
}
