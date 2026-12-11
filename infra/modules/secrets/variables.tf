variable "prefix" { type = string }

variable "password_length" {
  type        = number
  description = "generated password length; must be >= the variant password_min_length"
}

variable "password_require_symbol" { type = bool }
